#!/usr/bin/env bash
# READ-ONLY probe (run as swnw, no sudo). Why do Instagram DMs on the Sono account never reach the dashboard?
# Prints ONLY: permission NAMES granted to the token, yes/no flags, counts, response times (seconds), error codes. No customer names / text / ids beyond a masked tail.
#   bash instagram-dm-probe.sh
set -euo pipefail
SF=${SECRETS_FILE:-/home/swnw/.config/swnw/secrets/functions-secrets.json}; GRAPH=${GRAPH:-https://graph.facebook.com/v26.0}
python3 -I - "$SF" "$GRAPH" <<'PY'
import sys, json, urllib.request, urllib.parse, urllib.error, time
sf, graph = sys.argv[1:3]; tok = json.load(open(sf)).get("META_PAGE_TOKEN_SONO")
def raw(url, t=45):
    s = time.time()
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "curl/8.5.0"}), timeout=t) as r: d = json.load(r)
    except urllib.error.HTTPError as e:
        try: er = json.load(e).get("error", {}); d = {"_err": "code %s/%s" % (er.get("code"), er.get("error_subcode") or "-")}
        except Exception: d = {"_err": "HTTP %s" % e.code}
    except Exception as e: d = {"_err": "net %s" % type(e).__name__}
    return d, round(time.time() - s, 1)
def g(path, t=45, **p): p["access_token"] = tok; return raw(graph + "/" + path + "?" + urllib.parse.urlencode(p), t)
mask = lambda s: "…" + str(s)[-4:]
pg, _ = g("me", fields="id,instagram_business_account"); pid = pg.get("id"); ig = (pg.get("instagram_business_account") or {}).get("id")
print("page id %s · instagram account linked to the page: %s %s" % (mask(pid), "YES" if ig else "NO", mask(ig) if ig else ""))
dbg, dt = g("debug_token", input_token=tok)
dd = dbg.get("data", {}) if "_err" not in dbg else {}
if dd: print("token: type=%s valid=%s expires=%s scopes(%d)=%s" % (dd.get("type"), dd.get("is_valid"), dd.get("expires_at") or "never", len(dd.get("scopes", [])), ", ".join(sorted(dd.get("scopes", [])))))
else: print("debug_token: %s" % dbg.get("_err", "no data"))
pm, dt = g("me/permissions")
if "_err" in pm: print("permissions: ERROR %s" % pm["_err"])
else:
    gr = sorted(x["permission"] for x in pm.get("data", []) if x.get("status") == "granted"); print("granted permissions (%d): %s" % (len(gr), ", ".join(gr)))
    print("instagram_manage_messages granted: %s · pages_messaging granted: %s" % ("YES" if "instagram_manage_messages" in gr else "NO", "YES" if "pages_messaging" in gr else "NO"))
sa, _ = g(pid + "/subscribed_apps"); print("page subscribed_apps fields:", [f for a in sa.get("data", []) for f in a.get("subscribed_fields", [])] if "_err" not in sa else "ERROR " + sa["_err"])
print("== Instagram conversations list (platform=instagram) — seconds and result per variant (timeout 45 s)")
for lab, p in [("limit=1 fields=id", {"limit": "1", "fields": "id"}), ("limit=5 fields=id,updated_time", {"limit": "5", "fields": "id,updated_time"}), ("limit=10 fields=id,updated_time", {"limit": "10", "fields": "id,updated_time"}), ("limit=25 fields=id,updated_time", {"limit": "25", "fields": "id,updated_time"})]:
    d, t = g(pid + "/conversations", platform="instagram", **p)
    print("  %-34s %5.1fs  %s" % (lab, t, ("ERROR " + d["_err"]) if "_err" in d else "n=%d next-page=%s" % (len(d.get("data", [])), "yes" if d.get("paging", {}).get("next") else "no")))
    time.sleep(0.5)
if ig:
    d, t = g(ig + "/conversations", platform="instagram", limit="5", fields="id,updated_time"); print("  via instagram account id           %5.1fs  %s" % (t, ("ERROR " + d["_err"]) if "_err" in d else "n=%d" % len(d.get("data", []))))
    d, t = g(ig + "/subscribed_apps"); print("instagram subscribed_apps: %5.1fs %s" % (t, ("ERROR " + d["_err"]) if "_err" in d else [f for a in d.get("data", []) for f in a.get("subscribed_fields", [])]))
d, t = g(pid + "/conversations", platform="instagram", limit="1", fields="id,updated_time")
if "_err" not in d and d.get("data"):
    cid = d["data"][0]["id"]; m, t2 = g(cid + "/messages", limit="3", fields="id,created_time,from"); print("first thread messages read: %5.1fs %s" % (t2, ("ERROR " + m["_err"]) if "_err" in m else "n=%d" % len(m.get("data", []))))
PY
