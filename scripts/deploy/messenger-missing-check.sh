#!/usr/bin/env bash
# READ-ONLY. Why are the owner's 06:11 / 06:27 Cairo messages («ممكن اطلب طلب») not in public.social_messages? Run as swnw (docker), no sudo.
# Prints ONLY times (Cairo), page/customer flags, message LENGTHS, statuses, categories, flow stage/reason — never message text, never a name/phone, never a token.
# 1) DB: the rows of conversation t_225850… on dr_dina since 05:40 Cairo + its flow state + the meta cooldown rows (names + until). 2) Graph (page token read from the secrets file inside python, never printed):
#    conversations?user_id=<psid> → the last 10 messages: created_time, from page/customer, length → compare with (1): if Graph shows them and the DB does not, our sync skipped them; if Graph does not show them, Meta is not delivering them to the API.
set -euo pipefail
SF=${SECRETS_FILE:-/home/swnw/.config/swnw/secrets/functions-secrets.json}; GRAPH=${GRAPH:-https://graph.facebook.com/v26.0}
DB=$(docker ps --format '{{.Names}} {{.Image}}' | awk '$1 ~ /supabase-db|-db-|_db_/ || $2 ~ /supabase\/postgres/ {print $1; exit}'); [ -n "$DB" ] || { echo "db container not found"; exit 1; }
q(){ docker exec -i "$DB" psql -U postgres -d postgres -X -At -F ' | ' -c "set default_transaction_read_only=on" -c "$1" 2>&1 | { grep -v '^SET$' || true; }; }
echo "== 1a. rows of the conversation since 05:40 Cairo (time | is_page | status | category | length | error?)"
q "select to_char(sent_at at time zone 'Africa/Cairo','MM-DD HH24:MI:SS') t, is_page, status, coalesce(category,'-') c, length(message) l, (last_error is not null) e from public.social_messages where brand='dr_dina' and platform='facebook' and conversation_id like 't\\_225850%' and sent_at >= timestamptz '2026-12-18 05:40:00+02' order by sent_at"
echo "== 1b. flow state (stage | handoff_reason | expect | unclear | handoff_at | updated_at) — no name/phone selected"
q "select stage, coalesce(handoff_reason,'-'), coalesce(expect,'-'), unclear, to_char(handoff_at at time zone 'Africa/Cairo','HH24:MI:SS'), to_char(updated_at at time zone 'Africa/Cairo','HH24:MI:SS') from public.messenger_flow_state where conversation_id like 't\\_225850%' and brand='dr_dina'"
echo "== 1c. meta cooldown rows (key | until/reason fields only)"
q "select key, left(value::text,120) from public.social_settings where key like 'meta_cooldown%' or key = 'comments_run_mode'"
PSID=$(q "select distinct sender_id from public.social_messages where brand='dr_dina' and platform='facebook' and not is_page and conversation_id like 't\\_225850%' and sender_id is not null" | tr -d '[:space:]')
case "$PSID" in ''|*[!0-9]*) echo "STOP: expected exactly one numeric customer id, got '${#PSID}' chars"; exit 1;; esac
echo "== 2. Graph view (psid …${PSID: -4}): time Cairo | from | length | known to the DB?"
IDS=$(python3 -I - "$SF" "$GRAPH" "$PSID" <<'PY'
import sys, json, urllib.request, urllib.parse, urllib.error, datetime
sf, graph, psid = sys.argv[1:4]; tok = json.load(open(sf)).get("META_PAGE_TOKEN_DR_DINA")
def g(path, **p):
    p["access_token"] = tok
    try:
        with urllib.request.urlopen(graph + "/" + path + "?" + urllib.parse.urlencode(p), timeout=20) as r: return json.load(r)
    except urllib.error.HTTPError as e:
        try: er = json.load(e).get("error", {}); print("Graph error code", er.get("code"), er.get("error_subcode") or "")
        except Exception: print("Graph HTTP", e.code)
        sys.exit(2)
pid = g("me", fields="id")["id"]
d = g(pid + "/conversations", platform="messenger", user_id=psid, fields="id,updated_time,messages.limit(10){id,created_time,from,message}", limit="1")
for c in d.get("data", []):
    print("conversation updated_time(UTC):", c.get("updated_time"), file=sys.stderr)
    for m in c.get("messages", {}).get("data", []):
        t = datetime.datetime.strptime(m["created_time"].replace("+0000", ""), "%Y-%m-%dT%H:%M:%S") + datetime.timedelta(hours=2)
        who = "PAGE" if str(m.get("from", {}).get("id")) == str(pid) else "customer"
        print("%s|%s|%d|%s" % (t.strftime("%m-%d %H:%M:%S"), who, len(m.get("message") or ""), m["id"]))
if not d.get("data"): print("no conversation returned for this user id", file=sys.stderr)
PY
)
echo "$IDS" | while IFS='|' read -r t who len mid; do [ -z "$t" ] && continue
  k=$(q "select count(*) from public.social_messages where id='facebook:$mid'" | tr -d '[:space:]'); echo "  $t | $who | len $len | in DB: $([ "$k" = 1 ] && echo yes || echo NO)"; done
