#!/usr/bin/env bash
# Messenger webhook WIRING (v2 2026-12-18: in-place write that keeps inode/mode/owner and the file's own formatting, per-line HTTP code + first 60 chars, in-container checks, diagnostics before a rollback)
# Messenger webhook WIRING (owner 2026-12-18, instant replies). Run as the server user «swnw» (docker, no sudo), through the ops bridge:
#   bash meta-webhook-wire.sh --inspect          # read-only: names/booleans only, never a value
#   bash meta-webhook-wire.sh                    # apply (reads the dropped app secret from Vault, generates the verify token, writes both into the functions secrets file,
#                                                #        recreates ONLY the functions service, smoke, then wires Meta over the Graph API)
#   bash meta-webhook-wire.sh --rollback DIR     # put the secrets file back from DIR (the backup folder the apply printed) and recreate ONLY the functions service
# WHAT IT DOES, in order (any failure BEFORE the Graph step restores the file + the service automatically):
#  1. App secret: read from Vault ('drop:META_APP_SECRET', dropped from the dashboard «إدخال مفتاح سري») INSIDE the DB container; checked ^[0-9a-f]{32}$; never printed, never in a command line.
#  2. Verify token: generated here with openssl (48 hex); if the file already has MESSENGER_WEBHOOK_VERIFY_TOKEN it is kept (so a re-run does not break an existing Meta subscription).
#  3. functions-secrets.json (the file the functions main worker merges into every function's env): timestamped 0600 backup, JSON validated before and after, ONLY these two keys added/updated, atomic replace, same owner/mode.
#  4. Recreate ONLY the functions service. Smoke: meta-comments POST without auth = own 401 AUTH_REQUIRED · webhook GET with a wrong token = 403 · GET handshake with the REAL token answers the challenge ·
#     POST with a bad signature = 401 · POST with a correct signature (empty page event) = 200 — proves the function sees both values without showing them.
#  5. Meta (Graph v26): app id from debug_token of a page token; app access token = app_id|app_secret (kept in memory); POST /{app-id}/subscriptions (object=page, callback_url, verify_token,
#     fields = messages, messaging_postbacks, messaging_referrals); GET it back and print object / callback host+path / fields / active only; then POST /{page-id}/subscribed_apps for both pages with their
#     page tokens and print per page OK or the error CODE (+ subcode) only. A Graph failure does NOT roll the file back (the secrets are right) — it is reported.
# PRINTS ONLY: step names, OK/STOP, masked ids (last 4), field names, host + path, Graph error codes. NEVER: the app secret, the verify token, any token, the app access token.
# Env (optional): STACK_DIR (/home/swnw/selfhost/supabase), SECRETS_FILE (/home/swnw/.config/swnw/secrets/functions-secrets.json), API (https://api.swnwclinics.com), GRAPH (https://graph.facebook.com/v26.0),
#   SWNW_HOME (/home/swnw), CONTAINER, DB_CONTAINER, SKIP_GRAPH=1 (stop after the smoke), API_LOCAL (optional local gateway, e.g. http://127.0.0.1:8000 — used when the public URL is blocked by Cloudflare).
set -euo pipefail
STACK=${STACK_DIR:-/home/swnw/selfhost/supabase}; API=${API:-https://api.swnwclinics.com}; GRAPH=${GRAPH:-https://graph.facebook.com/v26.0}
SWNW_HOME=${SWNW_HOME:-/home/swnw}; BACKUPS=$SWNW_HOME/swnw-deploy-backups; SF=${SECRETS_FILE:-$SWNW_HOME/.config/swnw/secrets/functions-secrets.json}
FIELDS=messages,messaging_postbacks,messaging_referrals
log(){ printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die(){ log "STOP: $*"; exit 1; }
command -v docker >/dev/null || die "docker not found for $(id -un)"; docker ps >/dev/null 2>&1 || die "$(id -un) cannot use docker"
command -v python3 >/dev/null || die "python3 missing"; command -v openssl >/dev/null || die "openssl missing"
[ -f "$SF" ] || die "secrets file not found: $SF (set SECRETS_FILE)"
find_container(){ if [ -n "${CONTAINER:-}" ]; then echo "$CONTAINER"; return; fi; docker ps --format '{{.Names}} {{.Image}}' 2>/dev/null | awk '/edge-runtime|edge-functions/ {print $1; exit}'; }
find_db(){ if [ -n "${DB_CONTAINER:-}" ]; then echo "$DB_CONTAINER"; return; fi; docker ps --format '{{.Names}} {{.Image}}' 2>/dev/null | awk '$1 ~ /supabase-db|-db-|_db_/ || $2 ~ /supabase\/postgres/ {print $1; exit}'; }
compose_service(){ docker inspect -f '{{ index .Config.Labels "com.docker.compose.service" }}' "$1" 2>/dev/null || true; }
compose(){ (cd "$STACK" && if docker compose version >/dev/null 2>&1; then docker compose "$@"; else docker-compose "$@"; fi); }
C=$(find_container || true); [ -n "$C" ] || die "edge-functions container not found (set CONTAINER=name)"
SVC=$(compose_service "$C"); SVC=${SVC:-functions}

# ---- one python helper: file edits, smoke and Graph. Values come in on stdin / from the file, never on a command line ----
read -r -d '' PYH <<'PY' || true
import sys, os, json, re, hmac, hashlib, urllib.request, urllib.parse, urllib.error, tempfile, time
def jload(p):
    with open(p) as f: d = json.load(f)
    if not isinstance(d, dict): raise SystemExit("secrets file is not a JSON object")
    return d
def mask(v): v = str(v); return "…" + v[-4:] if len(v) > 4 else "(short)"
def http(method, url, data=None, headers=None, timeout=20):
    body = urllib.parse.urlencode(data).encode() if isinstance(data, dict) else data
    hd = {"User-Agent": "curl/8.5.0", "Accept": "*/*"}; hd.update(headers or {})   # a normal UA: Cloudflare in front of api.swnwclinics.com blocks python-urllib («error code: 1010»)
    r = urllib.request.Request(url, data=body, method=method, headers=hd)
    try:
        with urllib.request.urlopen(r, timeout=timeout) as x: return x.status, x.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e: return e.code, e.read().decode("utf-8", "replace")
    except Exception as e: return 0, ""
def gerr(txt):
    try: e = json.loads(txt).get("error", {}); return "code %s%s" % (e.get("code", "?"), (" / subcode %s" % e["error_subcode"]) if e.get("error_subcode") else "")
    except Exception: return "no JSON answer"
mode, path = sys.argv[1], sys.argv[2]
if mode == "inspect":
    d = jload(path); print("keys present: META_APP_SECRET=%s MESSENGER_WEBHOOK_VERIFY_TOKEN=%s META_PAGE_TOKEN_DR_DINA=%s META_PAGE_TOKEN_SONO=%s META_PUBLISH_CRON_SECRET=%s" % tuple(bool(d.get(k)) for k in ("META_APP_SECRET","MESSENGER_WEBHOOK_VERIFY_TOKEN","META_PAGE_TOKEN_DR_DINA","META_PAGE_TOKEN_SONO","META_PUBLISH_CRON_SECRET")))
elif mode == "write":      # stdin: line1 app secret, line2 verify token (kept if the file has one). IN PLACE: same inode / mode / owner, the rest of the text byte-for-byte as it was
    secret = sys.stdin.readline().strip(); newvt = sys.stdin.readline().strip()
    assert re.fullmatch(r"[0-9a-f]{32}", secret), "bad app secret"; assert re.fullmatch(r"[0-9a-f]{48}", newvt), "bad generated token"
    raw = open(path, "rb").read().decode("utf-8"); d = json.loads(raw)
    if not isinstance(d, dict): raise SystemExit("secrets file is not a JSON object")
    vt = d.get("MESSENGER_WEBHOOK_VERIFY_TOKEN") or newvt; want = {"META_APP_SECRET": secret, "MESSENGER_WEBHOOK_VERIFY_TOKEN": vt}
    text = raw
    for k, v in want.items():
        pat = re.compile(r'("%s"\s*:\s*)"[^"\\]*"' % re.escape(k))
        if pat.search(text): text = pat.sub(lambda m: m.group(1) + '"' + v + '"', text, count=1)
        else:
            end = text.rstrip().rfind("}"); head = text[:end].rstrip(); tail = text[end:]
            m = re.search(r'\n([ \t]+)"', text); multi = "\n" in text.strip()
            sep = "" if head.rstrip().endswith("{") else ","
            if multi and m: text = head + sep + "\n" + m.group(1) + '"' + k + '": "' + v + '"\n' + tail
            else: text = head + sep + '"' + k + '":"' + v + '"' + tail
    chk = json.loads(text)
    assert all(chk.get(k) == v for k, v in want.items()), "validation failed (new keys)"
    assert {k: v for k, v in chk.items() if k not in want} == {k: v for k, v in d.items() if k not in want}, "validation failed (other keys changed)"
    with open(path, "r+b") as f: f.seek(0); f.write(text.encode("utf-8")); f.truncate()
    print("wrote 2 keys in place (verify token %s)" % ("kept" if d.get("MESSENGER_WEBHOOK_VERIFY_TOKEN") else "new"))
elif mode == "smoke":
    api = sys.argv[3]; tries = int(sys.argv[4]) if len(sys.argv) > 4 else 12; d = jload(path); vt, sec = d.get("MESSENGER_WEBHOOK_VERIFY_TOKEN", ""), d.get("META_APP_SECRET", ""); H = {"Content-Type": "application/json"}; ok = True
    show = lambda t: re.sub(r"[0-9a-fA-F]{24,}", "***", (t or "").replace("\n", " "))[:60]
    def chk(name, cond, code, body):
        global ok; ok = ok and cond; print("  %-52s %s  HTTP %s  «%s»" % (name, "OK  " if cond else "FAIL", code, show(body)))
    for i in range(tries):
        c1, t1 = http("POST", api + "/functions/v1/meta-comments", b"{}", H); c2, t2 = http("GET", api + "/functions/v1/meta-messenger-webhook")
        if c1 == 401 and c2 == 403: break
        time.sleep(2)
    if "error code: 1010" in (t1 or "") + (t2 or "") or c1 == 403 and (t1 or "").strip().startswith("error code:"):
        print("  smoke BLOCKED by Cloudflare (HTTP %s «%s») — this is NOT a function failure; nothing was checked from here" % (c1, show(t1))); sys.exit(3)
    chk("meta-comments POST no auth = 401 AUTH_REQUIRED", c1 == 401 and "AUTH_REQUIRED" in t1, c1, t1); chk("webhook GET no token = 403", c2 == 403, c2, t2)
    c, t = http("GET", api + "/functions/v1/meta-messenger-webhook?" + urllib.parse.urlencode({"hub.mode": "subscribe", "hub.verify_token": "x" * 48, "hub.challenge": "777"})); chk("webhook GET wrong token = 403", c == 403, c, t)
    c, t = http("GET", api + "/functions/v1/meta-messenger-webhook?" + urllib.parse.urlencode({"hub.mode": "subscribe", "hub.verify_token": vt, "hub.challenge": "424242"})); chk("webhook GET real token answers the challenge", c == 200 and t == "424242", c, t)
    body = json.dumps({"object": "page", "entry": []}).encode()
    c, t = http("POST", api + "/functions/v1/meta-messenger-webhook", body, dict(H, **{"X-Hub-Signature-256": "sha256=" + "0" * 64})); chk("webhook POST bad signature = 401", c == 401, c, t)
    sig = "sha256=" + hmac.new(sec.encode(), body, hashlib.sha256).hexdigest()
    c, t = http("POST", api + "/functions/v1/meta-messenger-webhook", body, dict(H, **{"X-Hub-Signature-256": sig})); chk("webhook POST correct signature = 200", c == 200, c, t)
    sys.exit(0 if ok else 1)
elif mode == "graph":
    graph, cb = sys.argv[3], sys.argv[4]; fields = sys.argv[5]; d = jload(path); vt, sec = d["MESSENGER_WEBHOOK_VERIFY_TOKEN"], d["META_APP_SECRET"]
    pages = [("Dr. Dina", d.get("META_PAGE_TOKEN_DR_DINA")), ("Sono", d.get("META_PAGE_TOKEN_SONO"))]; pages = [(n, t) for n, t in pages if t]
    if not pages: print("  no page token in the file — cannot ask Meta"); sys.exit(2)
    t0 = pages[0][1]; c, txt = http("GET", graph + "/debug_token?" + urllib.parse.urlencode({"input_token": t0, "access_token": t0}))
    try: app = str(json.loads(txt)["data"]["app_id"])
    except Exception: print("  app id: could not read from debug_token (%s)" % gerr(txt)); sys.exit(2)
    print("  app id %s" % mask(app)); tok = app + "|" + sec
    c, txt = http("POST", graph + "/%s/subscriptions" % app, {"object": "page", "callback_url": cb, "verify_token": vt, "fields": fields, "include_values": "true", "access_token": tok})
    print("  app subscription: %s" % ("OK" if c == 200 and '"success":true' in txt.replace(" ", "") else "REFUSED (%s)" % gerr(txt)))
    c, txt = http("GET", graph + "/%s/subscriptions?%s" % (app, urllib.parse.urlencode({"access_token": tok})))
    try:
        for s in json.loads(txt).get("data", []):
            if s.get("object") != "page": continue
            u = urllib.parse.urlparse(s.get("callback_url", "")); fl = ",".join(sorted(x["name"] if isinstance(x, dict) else str(x) for x in s.get("fields", [])))
            print("  read back: object=%s callback=%s%s active=%s fields=%s" % (s.get("object"), u.netloc, u.path, s.get("active"), fl))
    except Exception: print("  read back: no readable answer (%s)" % gerr(txt))
    for name, pt in pages:
        c, txt = http("GET", graph + "/me?" + urllib.parse.urlencode({"fields": "id", "access_token": pt}))
        try: pid = str(json.loads(txt)["id"])
        except Exception: print("  page %s: could not read the page id (%s)" % (name, gerr(txt))); continue
        c, txt = http("POST", graph + "/%s/subscribed_apps" % pid, {"subscribed_fields": fields, "access_token": pt})
        if c == 200 and '"success":true' in txt.replace(" ", ""): print("  page %s (%s): subscribed OK" % (name, mask(pid)))
        else: print("  page %s (%s): REFUSED (%s)%s" % (name, mask(pid), gerr(txt), " — needs the pages_manage_metadata permission: do the Messenger API settings step by hand" if '"code":200' in txt.replace(" ", "") or '"code":10' in txt.replace(" ", "") else ""))
PY
py(){ python3 -I -c "$PYH" "$@"; }

recreate(){
  compose up -d --no-deps --force-recreate "$SVC" >/dev/null; log "recreated ONLY the service $SVC"
  local i; for i in $(seq 1 40); do C2=$(find_container || true); [ -n "$C2" ] && docker exec "$C2" true 2>/dev/null && { C=$C2; return 0; }; sleep 1; done
  die "edge-functions container did not come back"
}
restore(){ local bk=$1; cp -a "$bk/functions-secrets.json.bak" "$SF" && log "restored the secrets file from $bk"; }

case "${1:-}" in
  --inspect)
    log "secrets file $SF ($(stat -c '%a %U' "$SF")) · container $C (service $SVC) · stack $STACK"
    py inspect "$SF" || die "the secrets file is not valid JSON"
    DB=$(find_db || true); if [ -n "$DB" ]; then
      N=$(docker exec -i "$DB" psql -U postgres -d postgres -X -At -c "set default_transaction_read_only=on" -c "select count(*) from vault.secrets where name='drop:META_APP_SECRET'" 2>/dev/null | grep -v '^SET$' | tr -d '[:space:]' || true)
      log "Vault drop:META_APP_SECRET present: ${N:-unknown} (1 = the owner has dropped it)"; else log "db container not found (set DB_CONTAINER)"; fi
    exit 0;;
  --rollback)
    BK=${2:?backup dir}; [ -f "$BK/functions-secrets.json.bak" ] || die "no backup in $BK"
    restore "$BK"; recreate; py inspect "$SF"; log "rollback done (Meta's own subscription, if it was made, still points to the webhook — it will answer 503 until the keys are back; remove it in the Meta app if you want it gone)"; exit 0;;
  "") ;;
  *) die "usage: (no argument = apply) | --inspect | --rollback DIR";;
esac

# ---------- 1. read the dropped app secret from Vault, inside the DB container ----------
DB=$(find_db || true); [ -n "$DB" ] || die "db container not found (set DB_CONTAINER=name)"
APPSEC=$(docker exec -i "$DB" psql -U postgres -d postgres -X -At -c "set default_transaction_read_only=on" -c "select decrypted_secret from vault.decrypted_secrets where name='drop:META_APP_SECRET'" 2>/dev/null | grep -v '^SET$' | tr -d '[:space:]' || true)
[ -n "$APPSEC" ] || die "the owner has not dropped META_APP_SECRET yet (dashboard → لوحة التحكم → إدخال مفتاح سري) — nothing changed"
printf '%s' "$APPSEC" | grep -Eq '^[0-9a-f]{32}$' || die "the dropped value is not 32 lowercase hex characters — nothing changed"
log "app secret read from Vault (fingerprint $(printf '%s' "$APPSEC" | sha256sum | cut -c1-8))"
NEWVT=$(openssl rand -hex 24)

# ---------- 2-3. backup + write the two keys ----------
mkdir -p "$BACKUPS"; chmod 700 "$BACKUPS"; BK=$BACKUPS/meta-webhook-wire-$(date +%Y%m%d-%H%M%S)-$$; mkdir -p "$BK"; chmod 700 "$BK"
cp -a "$SF" "$BK/functions-secrets.json.bak"; chmod 600 "$BK/functions-secrets.json.bak"; log "backup dir: $BK"
printf '%s\n%s\n' "$APPSEC" "$NEWVT" | py write "$SF" || { restore "$BK"; die "could not write the secrets file — restored, nothing else changed"; }
unset APPSEC NEWVT
incontainer(){   # names / sizes / modes only — never a value
  log "inside the container ($C):"
  docker exec "$C" sh -c 'f=/run/swnw/functions-secrets.json; ls -l "$f" 2>&1 | cut -c1-80; for n in META_APP_SECRET MESSENGER_WEBHOOK_VERIFY_TOKEN META_PAGE_TOKEN_DR_DINA META_PUBLISH_CRON_SECRET; do printf "  name %-34s lines-with-it: " "$n"; grep -c "\"$n\"" "$f" 2>/dev/null || echo "cannot read"; done; printf "  readable by this user: "; [ -r "$f" ] && echo yes || echo NO; printf "  bytes: "; wc -c < "$f" 2>/dev/null || echo "-"' 2>&1 | head -12
  log "container log (last 15 lines, long hex masked):"
  docker logs --tail 15 "$C" 2>&1 | sed -E 's/[0-9a-fA-F]{24,}/***/g' | cut -c1-170
}
fail(){ log "$1 — diagnostics first, then restoring the file and the service"; incontainer || true; restore "$BK"; recreate || true; die "rolled back from $BK"; }

# ---------- 4. restart ONLY the functions service + smoke ----------
recreate
incontainer || true
log "smoke (API=$API):"; SM=0; py smoke "$SF" "$API" 12 || SM=$?
if [ "$SM" = 3 ] && [ -n "${API_LOCAL:-}" ]; then log "retrying the smoke on the local gateway $API_LOCAL"; SM=0; py smoke "$SF" "$API_LOCAL" 12 || SM=$?; fi
if [ "$SM" = 3 ]; then log "WARNING: the public URL is behind Cloudflare and blocked the smoke — NOT a function failure, so NO rollback. In-container checks above passed? Verify with curl: webhook GET with the verify token must echo the challenge. Meta's own verification at the Graph step is the real end-to-end test."
elif [ "$SM" != 0 ]; then fail "smoke FAILED"; fi
[ "${SKIP_GRAPH:-}" = 1 ] && { log "DONE up to the smoke (SKIP_GRAPH=1). Rollback: bash $0 --rollback $BK"; exit 0; }

# ---------- 5. Meta ----------
log "Meta (Graph):"; GR=0; py graph "$SF" "$GRAPH" "$API/functions/v1/meta-messenger-webhook" "$FIELDS" || GR=$?
[ "$GR" = 0 ] || log "the Graph step did not complete (exit $GR) — the secrets are in place; fix the line above or do the Meta clicks by hand"
log "DONE. ONE-LINE ROLLBACK: bash $0 --rollback $BK"
log "NEXT (main chat): delete the drop copy from Vault only AFTER this works: delete from vault.secrets where name='drop:META_APP_SECRET'"
