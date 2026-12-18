#!/usr/bin/env bash
# READ-ONLY. How many REAL customer Messenger messages of the last 14 days exist at Meta (folders inbox / other / page_done) but are MISSING from public.social_messages — dr_dina AND sono — per day and per folder,
# and how many of those threads never got ANY page reply. Run as swnw (docker, no sudo). Prints ONLY counts, Cairo dates, brand + folder names. No message text, no names, no phones, no ids, no tokens.
# Method: per brand and folder, list threads (cheap paging, nested last 20 messages: id/time/sender only), stop when a page's threads are all older than 14 days (hard cap 12 pages per folder);
# a customer message = a message whose sender is not the Page; «missing» = its id 'facebook:<mid>' is not in the DB. Messenger only (Instagram DMs are not covered here).
# Env: DAYS (14), SECRETS_FILE, GRAPH.   Takes a few minutes (polite pauses between Graph calls).
set -euo pipefail
SF=${SECRETS_FILE:-/home/swnw/.config/swnw/secrets/functions-secrets.json}; GRAPH=${GRAPH:-https://graph.facebook.com/v26.0}; DAYS=${DAYS:-14}
case "$DAYS" in ''|*[!0-9]*) echo "DAYS must be a number"; exit 1;; esac
DB=$(docker ps --format '{{.Names}} {{.Image}}' | awk '$1 ~ /supabase-db|-db-|_db_/ || $2 ~ /supabase\/postgres/ {print $1; exit}'); [ -n "$DB" ] || { echo "db container not found"; exit 1; }
TMPD=$(umask 077; mktemp -d); trap 'rm -rf "$TMPD"' EXIT
docker exec -i "$DB" psql -U postgres -d postgres -X -At -c "set default_transaction_read_only=on" -c "select id from public.social_messages where platform='facebook' and sent_at >= now() - interval '$((DAYS+2)) days'" 2>/dev/null | { grep -v '^SET$' || true; } > "$TMPD/known.txt"
echo "known message ids in the DB for the window: $(wc -l < "$TMPD/known.txt")"
python3 -I - "$SF" "$GRAPH" "$DAYS" "$TMPD/known.txt" <<'PY'
import sys, json, time, urllib.request, urllib.parse, urllib.error, datetime, collections
sf, graph, days, kf = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
known = set(l.strip() for l in open(kf)); secrets = json.load(open(sf))
now = datetime.datetime.utcnow(); cutoff = now - datetime.timedelta(days=days)
def raw(url):
    for attempt in range(3):
        try:
            with urllib.request.urlopen(url, timeout=40) as r: return json.load(r)
        except urllib.error.HTTPError as e:
            try: er = json.load(e).get("error", {}); code = er.get("code")
            except Exception: code = None
            if code in (4, 17, 32, 613) or e.code in (429, 500, 503): time.sleep(5 * (attempt + 1)); continue
            return {"_err": "code %s" % code}
        except Exception: time.sleep(3)
    return {"_err": "network"}
pt = lambda s: datetime.datetime.strptime(s.replace("+0000", ""), "%Y-%m-%dT%H:%M:%S")
cairo_day = lambda d: (d + datetime.timedelta(hours=2)).strftime("%m-%d")
for brand, key in (("dr_dina", "META_PAGE_TOKEN_DR_DINA"), ("sono", "META_PAGE_TOKEN_SONO")):
    tok = secrets.get(key)
    if not tok: print("\n== %s: no page token in the secrets file" % brand); continue
    me = raw(graph + "/me?" + urllib.parse.urlencode({"fields": "id", "access_token": tok}))
    if "_err" in me: print("\n== %s: cannot read the page (%s)" % (brand, me["_err"])); continue
    pid = str(me["id"]); print("\n== %s (page …%s)" % (brand, pid[-4:]))
    tot = collections.Counter(); miss = collections.Counter(); noreply = collections.Counter(); threads = collections.Counter(); perday = collections.defaultdict(lambda: collections.Counter())
    for folder in ("inbox", "other", "page_done"):
        url = graph + "/" + pid + "/conversations?" + urllib.parse.urlencode({"platform": "messenger", "folder": folder, "fields": "id,updated_time,messages.limit(20){id,created_time,from}", "limit": "10", "access_token": tok})
        for page in range(12):
            d = raw(url)
            if "_err" in d: print("  %s: Graph %s on page %d (counts below are partial for this folder)" % (folder, d["_err"], page + 1)); break
            cs = d.get("data", []); old = 0
            for c in cs:
                if not c.get("updated_time") or pt(c["updated_time"]) < cutoff: old += 1; continue
                ms = c.get("messages", {}).get("data", []); cust = [m for m in ms if str(m.get("from", {}).get("id")) != pid and m.get("created_time") and pt(m["created_time"]) >= cutoff]
                if not cust: continue
                threads[folder] += 1
                if not any(str(m.get("from", {}).get("id")) == pid for m in ms): noreply[folder] += 1
                for m in cust:
                    day = cairo_day(pt(m["created_time"])); tot[folder] += 1; perday[(day, folder)]["customer"] += 1
                    if "facebook:" + m["id"] not in known: miss[folder] += 1; perday[(day, folder)]["missing"] += 1
            nxt = d.get("paging", {}).get("next")
            if not cs or old == len(cs) or not nxt: break
            url = nxt; time.sleep(1.2)
        time.sleep(1.0)
    print("  per folder (customer messages in the window | missing from the DB | threads with customer msgs | threads with NO page reply at all):")
    for f in ("inbox", "other", "page_done"): print("    %-9s %4d | %4d | %3d | %3d" % (f, tot[f], miss[f], threads[f], noreply[f]))
    print("  TOTAL     %4d | %4d | %3d | %3d" % (sum(tot.values()), sum(miss.values()), sum(threads.values()), sum(noreply.values())))
    print("  per day (Cairo) and folder — only days with customer messages: customer / missing")
    for (day, f) in sorted(perday): print("    %s %-9s %3d / %3d" % (day, f, perday[(day, f)]["customer"], perday[(day, f)]["missing"]))
PY
