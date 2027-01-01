#!/usr/bin/env bash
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
#   SWNW_HOME (/home/swnw), CONTAINER, DB_CONTAINER, SKIP_GRAPH=1 (stop after the smoke).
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
    r = urllib.request.Request(url, data=body, method=method, headers=headers or {})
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
elif mode == "write":      # stdin: line1 app secret, line2 verify token (kept if the file has one)
    secret = sys.stdin.readline().strip(); newvt = sys.stdin.readline().strip()
    assert re.fullmatch(r"[0-9a-f]{32}", secret), "bad app secret"; assert re.fullmatch(r"[0-9a-f]{48}", newvt), "bad generated token"
    d = jload(path); vt = d.get("MESSENGER_WEBHOOK_VERIFY_TOKEN") or newvt
    before = {k: v for k, v in d.items() if k not in ("META_APP_SECRET", "MESSENGER_WEBHOOK_VERIFY_TOKEN")}
    d["META_APP_SECRET"] = secret; d["MESSENGER_WEBHOOK_VERIFY_TOKEN"] = vt
    st = os.stat(path); fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".fs.")
    with os.fdopen(fd, "w") as f: json.dump(d, f, indent=2); f.write("\n")
    os.chmod(tmp, st.st_mode & 0o777); 
    try: os.chown(tmp, st.st_uid, st.st_gid)
    except Exception: pass
    chk = jload(tmp); assert {k: v for k, v in chk.items() if k not in ("META_APP_SECRET", "MESSENGER_WEBHOOK_VERIFY_TOKEN")} == before and chk["META_APP_SECRET"] == secret, "validation failed"
    os.replace(tmp, path); print("wrote 2 keys (verify token %s)" % ("kept" if d["MESSENGER_WEBHOOK_VERIFY_TOKEN"] != newvt else "new"))
elif mode == "smoke":
    api = sys.argv[3]; d = jload(path); vt, sec = d.get("MESSENGER_WEBHOOK_VERIFY_TOKEN", ""), d.get("META_APP_SECRET", ""); H = {"Content-Type": "application/json"}; ok = True
    def chk(name, cond):
        global ok; ok = ok and cond; print("  %-62s %s" % (name, "OK" if cond else "FAIL"))
    for i in range(25):
        c1, t1 = http("POST", api + "/functions/v1/meta-comments", b"{}", H); c2, _ = http("GET", api + "/functions/v1/meta-messenger-webhook")
        if c1 == 401 and c2 == 403: break
        time.sleep(2)
    chk("meta-comments POST no auth = 401 AUTH_REQUIRED", c1 == 401 and "AUTH_REQUIRED" in t1); chk("webhook GET no token = 403", c2 == 403)
    c, _ = http("GET", api + "/functions/v1/meta-messenger-webhook?" + urllib.parse.urlencode({"hub.mode": "subscribe", "hub.verify_token": "x" * 48, "hub.challenge": "777"})); chk("webhook GET wrong token = 403", c == 403)
    c, t = http("GET", api + "/functions/v1/meta-messenger-webhook?" + urllib.parse.urlencode({"hub.mode": "subscribe", "hub.verify_token": vt, "hub.challenge": "424242"})); chk("webhook GET real token answers the challenge", c == 200 and t == "424242")
    body = json.dumps({"object": "page", "entry": []}).encode()
    c, _ = http("POST", api + "/functions/v1/meta-messenger-webhook", body, dict(H, **{"X-Hub-Signature-256": "sha256=" + "0" * 64})); chk("webhook POST bad signature = 401", c == 401)
    sig = "sha256=" + hmac.new(sec.encode(), body, hashlib.sha256).hexdigest()
    c, _ = http("POST", api + "/functions/v1/meta-messenger-webhook", body, dict(H, **{"X-Hub-Signature-256": sig})); chk("webhook POST correct signature = 200", c == 200)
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
fail(){ log "$1 — restoring the file and the service"; restore "$BK"; recreate || true; die "rolled back from $BK"; }

# ---------- 4. restart ONLY the functions service + smoke ----------
recreate
log "smoke:"; py smoke "$SF" "$API" || fail "smoke FAILED"
[ "${SKIP_GRAPH:-}" = 1 ] && { log "DONE up to the smoke (SKIP_GRAPH=1). Rollback: bash $0 --rollback $BK"; exit 0; }

# ---------- 5. Meta ----------
log "Meta (Graph):"; GR=0; py graph "$SF" "$GRAPH" "$API/functions/v1/meta-messenger-webhook" "$FIELDS" || GR=$?
[ "$GR" = 0 ] || log "the Graph step did not complete (exit $GR) — the secrets are in place; fix the line above or do the Meta clicks by hand"
log "DONE. ONE-LINE ROLLBACK: bash $0 --rollback $BK"
log "NEXT (main chat): delete the drop copy from Vault only AFTER this works: delete from vault.secrets where name='drop:META_APP_SECRET'"
