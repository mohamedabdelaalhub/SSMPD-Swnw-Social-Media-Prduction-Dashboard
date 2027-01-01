#!/usr/bin/env bash
# READ-ONLY probe v3 (run as swnw, no sudo). Instagram DM inbox: link between the Page and the Instagram account, token details, app mode, folder variants.
# Prints ONLY: our own account's username / masked id tails, booleans, counts, seconds, Meta error code + message text. No customer data.
set -euo pipefail
SF=${SECRETS_FILE:-/home/swnw/.config/swnw/secrets/functions-secrets.json}; GRAPH=${GRAPH:-https://graph.facebook.com/v26.0}
python3 -I - "$SF" "$GRAPH" <<'PY'
import sys, json, urllib.request, urllib.parse, urllib.error, time, datetime
sf, graph = sys.argv[1:3]; tok = json.load(open(sf)).get("META_PAGE_TOKEN_SONO")
def raw(url, t=40):
    s = time.time()
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "curl/8.5.0"}), timeout=t) as r: d = json.load(r)
    except urllib.error.HTTPError as e:
        try: er = json.load(e).get("error", {}); d = {"_err": "code %s/%s: %s" % (er.get("code"), er.get("error_subcode") or "-", str(er.get("message"))[:160])}
        except Exception: d = {"_err": "HTTP %s" % e.code}
    except Exception as e: d = {"_err": "net %s" % type(e).__name__}
    return d, round(time.time() - s, 1)
def g(path, t=40, **p): p["access_token"] = tok; return raw(graph + "/" + path + "?" + urllib.parse.urlencode(p), t)
mask = lambda s: "…" + str(s)[-4:] if s else "-"
ts = lambda v: datetime.datetime.utcfromtimestamp(v).strftime("%Y-%m-%d") if v else "never"
print("== token")
d, _ = g("debug_token", input_token=tok); dd = d.get("data", {}) if "_err" not in d else {}
if dd:
    print("  app id %s · type %s · valid %s · issued %s · expires %s · data access expires %s" % (mask(dd.get("app_id")), dd.get("type"), dd.get("is_valid"), ts(dd.get("issued_at")), ts(dd.get("expires_at")), ts(dd.get("data_access_expires_at"))))
    for gs in dd.get("granular_scopes", []): print("  granular %-28s targets=%s" % (gs.get("scope"), [mask(x) for x in gs.get("target_ids", [])]))
else: print("  debug_token", d.get("_err"))
print("== app (mode / category) via the token")
d, t = g("app", fields="id,name,category,link"); print("  ", d.get("_err") or {k: (mask(v) if k == "id" else v) for k, v in d.items()})
print("== page ↔ Instagram link")
pg, _ = g("me", fields="id,name,instagram_business_account,connected_instagram_account"); pid = pg.get("id")
print("  page", mask(pid), "· instagram_business_account", mask((pg.get("instagram_business_account") or {}).get("id")), "· connected_instagram_account", mask((pg.get("connected_instagram_account") or {}).get("id")), pg.get("_err", ""))
ig = (pg.get("instagram_business_account") or {}).get("id") or (pg.get("connected_instagram_account") or {}).get("id")
if ig:
    d, t = g(ig, fields="id,username,name,followers_count,media_count"); print("  IG account:", d.get("_err") or {k: (mask(v) if k == "id" else v) for k, v in d.items()}, "(%.1fs)" % t)
    d, t = g(ig, fields="has_profile_pic,is_published"); print("  IG extra:", d.get("_err") or d)
print("== Page messenger list for comparison (works?)")
d, t = g(pid + "/conversations", platform="messenger", limit="1", fields="id"); print("  messenger limit=1: %.1fs %s" % (t, d.get("_err") or "n=%d" % len(d.get("data", []))))
print("== Instagram conversation variants (page id, then IG id)")
for lab, base, p in [("page, folder=inbox", pid, {"platform": "instagram", "folder": "inbox", "limit": "1", "fields": "id"}), ("page, folder=other", pid, {"platform": "instagram", "folder": "other", "limit": "1", "fields": "id"}),
                     ("page, no fields", pid, {"platform": "instagram", "limit": "1"}), ("IG id, no platform", ig, {"limit": "1", "fields": "id"}), ("IG id, folder=other", ig, {"platform": "instagram", "folder": "other", "limit": "1", "fields": "id"})]:
    if not base: continue
    d, t = g(base + "/conversations", **p); print("  %-22s %5.1fs  %s" % (lab, t, d.get("_err") or "n=%d next=%s" % (len(d.get("data", [])), "yes" if d.get("paging", {}).get("next") else "no"))); time.sleep(0.5)
print("== subscriptions")
d, t = g(pid + "/subscribed_apps"); print("  page subscribed_apps:", d.get("_err") or [(mask(a.get("id")), a.get("subscribed_fields")) for a in d.get("data", [])])
if ig: d, t = g(ig + "/subscribed_apps"); print("  IG subscribed_apps:", d.get("_err") or d.get("data"))
print("== assigned pages/IG accounts of the token's user (names only)")
d, t = g("me/accounts", fields="id,name", limit="5"); print("  me/accounts:", d.get("_err") or [(mask(x.get("id")), x.get("name")) for x in d.get("data", [])])
PY
