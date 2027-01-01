#!/usr/bin/env bash
# READ-ONLY probe (run as swnw, no sudo). Prints ONLY: counts, times (Cairo), masked thread ids (last 4), folder names, yes/NO. No text, names, phones, tokens.
# Question: where does Meta keep the owner's thread (…4068) and why is it not in the poll's first 20? For each folder (none / inbox / other / page_done / spam) and with/without platform=messenger:
#   the first 20 threads' updated_time range, how many are newer than 36h, whether the owner's thread is in it, whether there is a next page. Plus: does paging (up to 5 pages of 25, fields id,updated_time only) reach it, and on which page.
set -euo pipefail
SF=${SECRETS_FILE:-/home/swnw/.config/swnw/secrets/functions-secrets.json}; GRAPH=${GRAPH:-https://graph.facebook.com/v26.0}
python3 -I - "$SF" "$GRAPH" <<'PY'
import sys, json, urllib.request, urllib.parse, urllib.error, datetime, time
sf, graph = sys.argv[1:3]; tok = json.load(open(sf)).get("META_PAGE_TOKEN_DR_DINA")
def raw(url):
    try:
        with urllib.request.urlopen(url, timeout=25) as r: return json.load(r)
    except urllib.error.HTTPError as e:
        try: er = json.load(e).get("error", {}); return {"_err": "code %s/%s" % (er.get("code"), er.get("error_subcode") or "-")}
        except Exception: return {"_err": "HTTP %s" % e.code}
    except Exception as e: return {"_err": "net %s" % type(e).__name__}
def g(path, **p): p["access_token"] = tok; return raw(graph + "/" + path + "?" + urllib.parse.urlencode(p))
cairo = lambda s: (datetime.datetime.strptime(s.replace("+0000", ""), "%Y-%m-%dT%H:%M:%S") + datetime.timedelta(hours=2)).strftime("%m-%d %H:%M")
pid = g("me", fields="id")["id"]; OWN = "4068"
# the owner's thread id: via the user_id query of the check script's logic is not available here → find it as the thread whose id ends with 4068
now = datetime.datetime.utcnow()
def summarize(label, **p):
    d = g(pid + "/conversations", fields="id,updated_time", limit="20", **p)
    if "_err" in d: print("  %-34s ERROR %s" % (label, d["_err"])); return
    cs = d.get("data", []); ts = [c.get("updated_time") for c in cs if c.get("updated_time")]
    fresh = sum(1 for t in ts if (now - datetime.datetime.strptime(t.replace("+0000", ""), "%Y-%m-%dT%H:%M:%S")).total_seconds() < 36 * 3600)
    mine = any(str(c.get("id")).endswith(OWN) for c in cs)
    print("  %-34s n=%2d  first=%s  last=%s  newer-than-36h=%d  owner-thread-in-first-20=%s  next-page=%s" % (label, len(cs), cairo(ts[0]) if ts else "-", cairo(ts[-1]) if ts else "-", fresh, "YES" if mine else "no", "yes" if d.get("paging", {}).get("next") else "no"))
print("== first page of 20 (fields id,updated_time) per variant")
for lab, p in [("no platform, no folder", {}), ("platform=messenger", {"platform": "messenger"}), ("platform=messenger folder=inbox", {"platform": "messenger", "folder": "inbox"}),
               ("platform=messenger folder=other", {"platform": "messenger", "folder": "other"}), ("platform=messenger folder=page_done", {"platform": "messenger", "folder": "page_done"}),
               ("platform=messenger folder=spam", {"platform": "messenger", "folder": "spam"}), ("folder=inbox (no platform)", {"folder": "inbox"})]:
    summarize(lab, **p); time.sleep(0.4)
print("== paging the poll's own query (platform=messenger, 25 per page, ids+times only), up to 5 pages")
url = graph + "/" + pid + "/conversations?" + urllib.parse.urlencode({"platform": "messenger", "fields": "id,updated_time", "limit": "25", "access_token": tok}); total = 0
for page in range(1, 6):
    d = raw(url)
    if "_err" in d: print("  page %d ERROR %s" % (page, d["_err"])); break
    cs = d.get("data", []); total += len(cs); ts = [c["updated_time"] for c in cs if c.get("updated_time")]
    print("  page %d: n=%d first=%s last=%s owner-thread=%s sorted-desc=%s" % (page, len(cs), cairo(ts[0]) if ts else "-", cairo(ts[-1]) if ts else "-", "YES" if any(str(c.get("id")).endswith(OWN) for c in cs) else "no", ts == sorted(ts, reverse=True)))
    url = d.get("paging", {}).get("next")
    if not url: break
    time.sleep(0.4)
PY
