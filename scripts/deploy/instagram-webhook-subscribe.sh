#!/usr/bin/env bash
# ONE-SHOT, LIVE Meta change (run only after the owner's word) — subscribe the app to Instagram messaging webhooks so Sono's Instagram DMs reach meta-messenger-webhook (deploy #1618 FIRST).
#   bash instagram-webhook-subscribe.sh --dry-run   # prints every call with secrets masked, sends NOTHING (also does the read-only checks)
#   bash instagram-webhook-subscribe.sh             # does it
#   bash instagram-webhook-subscribe.sh --undo      # removes ONLY the app-level «instagram» object subscription (the «page» subscription is never touched)
# Runs as «swnw». Reads META_APP_SECRET, MESSENGER_WEBHOOK_VERIFY_TOKEN, META_PAGE_TOKEN_SONO from the functions-secrets file; never prints a value; Meta error text is scrubbed of them.
# Steps: 0) our webhook's GET verify answers the challenge (what Meta calls on save) · A) app-level subscription object=instagram, fields messages (+messaging_postbacks, messaging_seen) ·
#        B) page-level: make sure the Sono page still has messages, messaging_postbacks, messaging_referrals (only ADDS missing ones; Instagram messaging with Facebook login rides on the page subscription).
# On any failure: prints HTTP code + Meta's error text and stops. Prints objects+fields before and after.
set -euo pipefail
SF=${SECRETS_FILE:-/home/swnw/.config/swnw/secrets/functions-secrets.json}; GRAPH=${GRAPH:-https://graph.facebook.com/v26.0}
CB=${CALLBACK_URL:-https://api.swnwclinics.com/functions/v1/meta-messenger-webhook}
MODE=do; [ "${1:-}" = "--dry-run" ] && MODE=dry; [ "${1:-}" = "--undo" ] && MODE=undo
# IG_ACCOUNT=1 adds step C (per-account subscription POST /{ig-id}/subscribed_apps subscribed_fields=messages with the page token); off by default — use only if A+B did not deliver.
export IG_ACCOUNT=${IG_ACCOUNT:-0}
python3 -I - "$SF" "$GRAPH" "$CB" "$MODE" <<'PY'
import sys, os, json, urllib.request, urllib.parse, urllib.error
sf, graph, cb, mode = sys.argv[1:5]
S = json.load(open(sf)); app_secret = S.get("META_APP_SECRET"); vt = S.get("MESSENGER_WEBHOOK_VERIFY_TOKEN"); ptok = S.get("META_PAGE_TOKEN_SONO")
if not (app_secret and vt and ptok): print("STOP: a required secret is missing (names only: META_APP_SECRET / MESSENGER_WEBHOOK_VERIFY_TOKEN / META_PAGE_TOKEN_SONO)"); sys.exit(1)
SECRETS = [x for x in (app_secret, vt, ptok) if x]
def scrub(t):
    t = str(t)
    for s in SECRETS: t = t.replace(s, "***")
    return t
def call(method, url, data=None):
    req = urllib.request.Request(url, data=urllib.parse.urlencode(data).encode() if data is not None else None, method=method, headers={"User-Agent": "curl/8.5.0"})
    try:
        with urllib.request.urlopen(req, timeout=40) as r: return r.status, r.read().decode()
    except urllib.error.HTTPError as e: return e.code, e.read().decode()
    except Exception as e: return 0, "net %s" % type(e).__name__
def js(b):
    try: return json.loads(b)
    except Exception: return {"_raw": scrub(b)[:200]}
def masked(url): return scrub(url)
# app id from the page token
st, b = call("GET", graph + "/debug_token?" + urllib.parse.urlencode({"input_token": ptok, "access_token": ptok})); d = js(b).get("data", {}); app = d.get("app_id")
if not app: print("STOP: cannot read the app id (HTTP %s %s)" % (st, scrub(b)[:200])); sys.exit(1)
app_tok = "%s|%s" % (app, app_secret); SECRETS.append(app_tok)
st, b = call("GET", graph + "/me?" + urllib.parse.urlencode({"fields": "id", "access_token": ptok})); page = js(b).get("id")
print("app …%s · page …%s · callback %s · mode %s" % (app[-4:], (page or "?")[-4:], cb, mode))
# 0) verify path of the LIVE webhook
ch = "chk%d" % abs(hash(cb)) ; q = urllib.parse.urlencode({"hub.mode": "subscribe", "hub.verify_token": vt, "hub.challenge": ch})
st, b = call("GET", cb + ("&" if "?" in cb else "?") + q); print("0) live GET verify: HTTP %s · challenge echoed: %s" % (st, "YES" if b == ch else "NO"))
bad = call("GET", cb + ("&" if "?" in cb else "?") + urllib.parse.urlencode({"hub.mode": "subscribe", "hub.verify_token": "wrong", "hub.challenge": ch})); print("   wrong token rejected: %s" % ("YES" if bad[1] != ch else "NO (!)"))
if b != ch: print("STOP: our webhook does not answer Meta's verify call — nothing was changed"); sys.exit(1)
def show(label):
    st, b = call("GET", "%s/%s/subscriptions?%s" % (graph, app, urllib.parse.urlencode({"access_token": app_tok}))); j = js(b)
    if st != 200: print("%s app subscriptions: HTTP %s %s" % (label, st, scrub(b)[:240])); return None
    out = [(x.get("object"), x.get("callback_url"), sorted(f.get("name") for f in x.get("fields", []))) for x in j.get("data", [])]
    for o in out: print("%s app subscription: object=%s callback=%s fields=%s" % (label, o[0], o[1], o[2]))
    if not out: print("%s app subscriptions: none" % label)
    return out
def pagefields(label):
    st, b = call("GET", "%s/%s/subscribed_apps?%s" % (graph, page, urllib.parse.urlencode({"access_token": ptok}))); j = js(b)
    if st != 200: print("%s page subscribed_apps: HTTP %s %s" % (label, st, scrub(b)[:240])); return None
    f = sorted({x for a in j.get("data", []) if str(a.get("id")) == str(app) for x in a.get("subscribed_fields", [])}); print("%s page subscribed_fields (this app): %s" % (label, f)); return f
before = show("before"); pf = pagefields("before")
st, b = call("GET", "%s/%s?%s" % (graph, page, urllib.parse.urlencode({"fields": "instagram_business_account", "access_token": ptok}))); ig = (js(b).get("instagram_business_account") or {}).get("id")
if ig:
    st, b = call("GET", "%s/%s/subscribed_apps?%s" % (graph, ig, urllib.parse.urlencode({"access_token": ptok}))); print("before IG account …%s subscribed_apps: HTTP %s %s" % (ig[-4:], st, scrub(b)[:200]))
C = os.environ.get("IG_ACCOUNT") == "1" and ig
IGF = "messages,messaging_postbacks,messaging_seen"
if mode == "undo":
    if mode == "undo": 
        print("UNDO: DELETE %s/%s/subscriptions object=instagram (page object untouched)" % (graph, app))
        st, b = call("DELETE", "%s/%s/subscriptions" % (graph, app), {"object": "instagram", "access_token": app_tok}); print("   HTTP %s %s" % (st, scrub(b)[:240]))
        show("after"); sys.exit(0 if st == 200 else 1)
if mode == "dry":
    print("DRY-RUN A) POST %s/%s/subscriptions  object=instagram callback_url=%s verify_token=*** fields=%s access_token=%s|***" % (graph, app, cb, IGF, app))
    need = [f for f in ("messages", "messaging_postbacks", "messaging_referrals") if f not in (pf or [])]
    print("DRY-RUN B) page %s: %s" % (page, ("POST %s/%s/subscribed_apps subscribed_fields=%s (adds only the missing ones, keeps current)" % (graph, page, ",".join(sorted(set((pf or []) + need)))) if need else "nothing to add — fields already present")))
    if C: print("DRY-RUN C) POST %s/%s/subscribed_apps subscribed_fields=messages access_token=***" % (graph, ig))
    sys.exit(0)
# A)
if any(o[0] == "instagram" for o in (before or [])): print("A) an instagram subscription already exists — it will be replaced with the same callback (Meta overwrites per object)")
st, b = call("POST", "%s/%s/subscriptions" % (graph, app), {"object": "instagram", "callback_url": cb, "verify_token": vt, "fields": IGF, "access_token": app_tok})
print("A) POST app subscription: HTTP %s %s" % (st, scrub(b)[:300]))
if st != 200:
    if "messaging_seen" in b or "field" in b.lower():
        st, b = call("POST", "%s/%s/subscriptions" % (graph, app), {"object": "instagram", "callback_url": cb, "verify_token": vt, "fields": "messages", "access_token": app_tok}); print("A) retry with fields=messages only: HTTP %s %s" % (st, scrub(b)[:300]))
    if st != 200: print("STOP"); sys.exit(1)
# B)
need = [f for f in ("messages", "messaging_postbacks", "messaging_referrals") if f not in (pf or [])]
if need:
    allf = ",".join(sorted(set((pf or []) + need))); st, b = call("POST", "%s/%s/subscribed_apps" % (graph, page), {"subscribed_fields": allf, "access_token": ptok}); print("B) POST page subscribed_apps (+%s): HTTP %s %s" % (",".join(need), st, scrub(b)[:240]))
    if st != 200: print("STOP"); sys.exit(1)
else: print("B) page fields already complete — nothing to change")
if C:
    st, b = call("POST", "%s/%s/subscribed_apps" % (graph, ig), {"subscribed_fields": "messages", "access_token": ptok}); print("C) POST IG account subscribed_apps: HTTP %s %s" % (st, scrub(b)[:240]))
    st, b = call("GET", "%s/%s/subscribed_apps?%s" % (graph, ig, urllib.parse.urlencode({"access_token": ptok}))); print("after IG account subscribed_apps: HTTP %s %s" % (st, scrub(b)[:200]))
show("after"); pagefields("after"); print("DONE. Undo: bash instagram-webhook-subscribe.sh --undo")
PY
