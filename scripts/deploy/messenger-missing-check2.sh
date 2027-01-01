#!/usr/bin/env bash
# READ-ONLY (v2). Run as swnw, no sudo. Prints ONLY: times (Cairo), counts, lengths, yes/NO flags, masked ids (last 4), stage names. No text, names, phones or tokens.
# A) the Graph list EXACTLY as the poll asks for it (platform=messenger, limit 20, messages.limit(6)): how many conversations, is the owner's thread in it, and for EVERY message of it «in DB?»
# B) ALL threads Meta has for the owner's customer id (no limit): thread id tail, updated_time, messages per thread, «in DB?» per message  (the earlier check used limit=1 and saw only the newest thread)
# C) the last run trace the function wrote (stages + durations + errors count) and the last 3 pg_net answers (mode, messages, deadline, errors).
set -euo pipefail
SF=${SECRETS_FILE:-/home/swnw/.config/swnw/secrets/functions-secrets.json}; GRAPH=${GRAPH:-https://graph.facebook.com/v26.0}
DB=$(docker ps --format '{{.Names}} {{.Image}}' | awk '$1 ~ /supabase-db|-db-|_db_/ || $2 ~ /supabase\/postgres/ {print $1; exit}'); [ -n "$DB" ] || { echo "db container not found"; exit 1; }
q(){ docker exec -i "$DB" psql -U postgres -d postgres -X -At -F ' | ' -c "set default_transaction_read_only=on" -c "$1" 2>&1 | { grep -v '^SET$' || true; }; }
PSID=$(q "select distinct sender_id from public.social_messages where brand='dr_dina' and platform='facebook' and not is_page and conversation_id like 't\\_225850%' and sender_id is not null" | tr -d '[:space:]')
case "$PSID" in ''|*[!0-9]*) echo "STOP: expected one numeric customer id"; exit 1;; esac
KNOWN=$(q "select id from public.social_messages where brand='dr_dina' and platform='facebook' and sent_at >= now() - interval '3 days'" | tr '\n' ' ')
echo "== C. last run trace (comments_last_run) + last pg_net answers"
q "select left(value::text, 700) from public.social_settings where key='comments_last_run'" | sed 's/"message[^,]*,//g' | cut -c1-700
q "select to_char(created at time zone 'Africa/Cairo','HH24:MI:SS') t, status_code, left(content::jsonb->>'mode',6) mode, content::jsonb->>'messages' msgs, content::jsonb->>'deadline' dl, jsonb_array_length(coalesce(content::jsonb->'errors','[]'::jsonb)) errs from net._http_response order by created desc limit 3" || true
KNOWN="$KNOWN" python3 -I - "$SF" "$GRAPH" "$PSID" <<'PY'
import sys, json, os, urllib.request, urllib.parse, urllib.error, datetime
sf, graph, psid = sys.argv[1:4]; tok = json.load(open(sf)).get("META_PAGE_TOKEN_DR_DINA"); known = set(os.environ.get("KNOWN", "").split())
def g(path, **p):
    p["access_token"] = tok
    try:
        with urllib.request.urlopen(graph + "/" + path + "?" + urllib.parse.urlencode(p), timeout=25) as r: return json.load(r)
    except urllib.error.HTTPError as e:
        try: er = json.load(e).get("error", {}); print("  Graph error code", er.get("code"), er.get("error_subcode") or "")
        except Exception: print("  Graph HTTP", e.code)
        return {}
cairo = lambda s: (datetime.datetime.strptime(s.replace("+0000", ""), "%Y-%m-%dT%H:%M:%S") + datetime.timedelta(hours=2)).strftime("%m-%d %H:%M:%S")
pid = g("me", fields="id").get("id")
def show(c, mark=""):
    ms = c.get("messages", {}).get("data", [])
    print("  thread …%s updated %s msgs=%d%s" % (str(c.get("id"))[-4:], cairo(c["updated_time"]) if c.get("updated_time") else "?", len(ms), mark))
    for m in ms:
        who = "PAGE" if str(m.get("from", {}).get("id")) == str(pid) else ("customer" + (" (OWNER)" if str(m.get("from", {}).get("id")) == psid else ""))
        print("     %s | %-18s | len %-3d | in DB: %s" % (cairo(m["created_time"]), who, len(m.get("message") or ""), "yes" if "facebook:" + m["id"] in known else "NO"))
print("== A. the poll's own list (platform=messenger, limit 20)")
d = g(pid + "/conversations", platform="messenger", fields="id,link,updated_time,messages.limit(6){id,message,from,created_time}", limit="20")
cs = d.get("data", []); print("  conversations returned:", len(cs), "· has next page:", bool(d.get("paging", {}).get("next")))
mine = [c for c in cs if any(str(m.get("from", {}).get("id")) == psid for m in c.get("messages", {}).get("data", []))]
print("  threads of the owner's customer id inside it:", len(mine))
for c in mine: show(c)
def simulate(c, label):
    ms = list(reversed(c.get("messages", {}).get("data", []))); isp = lambda m: str(m.get("from", {}).get("id")) == str(pid)
    last = max([i for i, m in enumerate(ms) if isp(m)], default=-1); waiting = [m for m in ms[last + 1:] if not isp(m)]
    if not ms: print("  [%s] no messages -> processConversation returns at once" % label); return
    if not waiting: print("  [%s] msgs=%d lastPageIdx=%d waiting=0 -> stored, nothing to answer" % (label, len(ms), last)); return
    age = (datetime.datetime.utcnow() - datetime.datetime.strptime(waiting[-1]["created_time"].replace("+0000", ""), "%Y-%m-%dT%H:%M:%S")).total_seconds() / 3600
    print("  [%s] msgs=%d lastPageIdx=%d waiting=%d latest age=%.1fh (%s 24h window) latest in DB: %s" % (label, len(ms), last, len(waiting), age, "outside" if age > 24 else "inside", "yes" if "facebook:" + waiting[-1]["id"] in known else "NO"))
for c in mine: simulate(c, "poll list thread …" + str(c.get("id"))[-4:])
print("  newest 3 threads of the list (updated time only):", ", ".join(cairo(c["updated_time"]) for c in cs[:3] if c.get("updated_time")))
print("== B. ALL threads Meta has for the owner's customer id (user_id filter, no limit)")
d = g(pid + "/conversations", platform="messenger", user_id=psid, fields="id,link,updated_time,messages.limit(10){id,message,from,created_time}")
cs2 = d.get("data", []); print("  threads:", len(cs2))
for c in cs2: show(c); simulate(c, "user_id thread …" + str(c.get("id"))[-4:])
print("== D. is the thread of the user_id query ALSO in the poll's list? ", ["…" + str(c.get("id"))[-4:] + (" yes" if any(x.get("id") == c.get("id") for x in cs) else " NO (missing from the poll list)") for c in cs2])
PY
