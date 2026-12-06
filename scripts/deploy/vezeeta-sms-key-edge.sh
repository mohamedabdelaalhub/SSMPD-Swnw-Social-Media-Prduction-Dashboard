#!/usr/bin/env bash
# Deploy edge function «vezeeta-sms-key» («كارت مفتاح فيزيتا», owner 2026-12-06) to the self-hosted Supabase, AFTER migration
# 20261206240000_secret_reveals is applied (the function calls public.secret_reveal_log). No new secret: it reads VEZEETA_SMS_SECRET,
# which vezeeta-sms.env already gives the functions container (scripts/deploy/vezeeta-sms-ingest-edge.sh).
# Runs as the server user «swnw» (has docker) — NO sudo:
#   FUNCTIONS_DIR=/home/swnw/selfhost/supabase/volumes/functions CONTAINER=supabase-edge-functions bash vezeeta-sms-key-edge.sh
#   … bash vezeeta-sms-key-edge.sh --rollback DIR    # undo (DIR = the backup folder the deploy printed)
# Steps: pre-flight (embedded index.ts md5 ba528dd8dc7b20d3e6247151ffcb7b56; the container already has VEZEETA_SMS_SECRET and SUPABASE_ANON_KEY — compared
# to empty only, never printed) → backup to /home/swnw/swnw-deploy-backups/vezeeta-sms-key-<ts>/ (0700) → write
# volumes/functions/vezeeta-sms-key/index.ts → restart the functions container (no env change, so a restart is enough) → checks:
# OPTIONS → 200/204; POST without a login → 401; POST with a made-up token → 401. The function itself checks the user's JWT and the
# super admin role, so it works whether or not the gateway checks the JWT. Nothing is revealed and nothing is logged by the checks.
set -euo pipefail
WANT=ba528dd8dc7b20d3e6247151ffcb7b56
FN=vezeeta-sms-key
API=${API:-https://api.swnwclinics.com}
SWNW_HOME=${SWNW_HOME:-/home/swnw}
BACKUPS=$SWNW_HOME/swnw-deploy-backups
log(){ printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die(){ log "STOP: $*"; exit 1; }
command -v docker >/dev/null || die "docker not found for $(id -un)"
docker ps >/dev/null 2>&1 || die "$(id -un) cannot use docker"
DIR=${FUNCTIONS_DIR:-/home/swnw/selfhost/supabase/volumes/functions}; [ -d "$DIR/main" ] || die "functions dir not found: $DIR (set FUNCTIONS_DIR)"
C=${CONTAINER:-$(docker ps --format '{{.Names}} {{.Image}}' 2>/dev/null | awk '/edge-runtime|edge-functions/ {print $1; exit}')}; [ -n "$C" ] || die "edge-runtime container not found (set CONTAINER)"
restart(){ docker restart "$C" >/dev/null; local i; for i in $(seq 1 40); do docker exec "$C" true 2>/dev/null && return 0; sleep 1; done; die "container $C did not come back"; }

if [ "${1:-}" = "--rollback" ]; then
  BK=${2:?backup dir}; [ -d "$BK" ] || die "no backup dir $BK"
  if [ -d "$BK/$FN.old" ]; then rm -rf "$DIR/$FN"; cp -a "$BK/$FN.old" "$DIR/$FN"; log "restored the previous $FN"; else rm -rf "$DIR/$FN"; log "removed $DIR/$FN"; fi
  restart; log "rollback done"; exit 0
fi

# ---------- pre-flight ----------
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
base64 -d > "$TMP/index.ts" <<'B64'
aW1wb3J0ICJqc3I6QHN1cGFiYXNlL2Z1bmN0aW9ucy1qcy9lZGdlLXJ1bnRpbWUuZC50cyI7Cmlt
cG9ydCB7IGNyZWF0ZUNsaWVudCB9IGZyb20gIm5wbTpAc3VwYWJhc2Uvc3VwYWJhc2UtanNAMiI7
CgovLyDCq9mD2KfYsdiqINmF2YHYqtin2K0g2YHZitiy2YrYqtinwrsgKG93bmVyIDIwMjYtMTIt
MDYgwqvYp9i52YXZhCDZg9in2LHYqiDZhdmB2KrYp9itINmB2YrYstmK2KrYp8K7KS4gUmV0dXJu
cyB0aGUgcGhvbmUga2V5IG9mIMKr2LHYs9in2YrZhCDZgdmK2LLZitiq2KfCuyAoRWRnZSBlbnYK
Ly8gVkVaRUVUQV9TTVNfU0VDUkVUIOKAlCB0aGUgc2FtZSB2YWx1ZSB2ZXplZXRhLXNtcy1pbmdl
c3QgY2hlY2tzKSB0byBhbiBBQ1RJVkUgU1VQRVIgQURNSU4gKGJhc2Ugcm9sZSkgb25seSwgYXQg
bW9zdCAzIHRpbWVzIGEgZGF5LAovLyBldmVyeSByZXZlYWwgbG9nZ2VkIChwdWJsaWMuc2VjcmV0
X3JldmVhbF9sb2cg4oaSIHNlY3JldF9yZXZlYWxzICsgYSDwn5SUIG5vdGljZSB0byBldmVyeSBz
dXBlciBhZG1pbikuIFRoZSBrZXkgaXMgbmV2ZXIgc3RvcmVkIGluIHRoZQovLyBkYXRhYmFzZSBh
bmQgbmV2ZXIgbG9nZ2VkLiBUaGUgZGFzaGJvYXJkIHNob3dzIGl0IGZvciA2MCBzZWNvbmRzIChh
c3NldHMvanMvYWRtaW4vZGV2aWNlLWtleXMuanMpLgoKY29uc3QgU1VQQUJBU0VfVVJMID0gRGVu
by5lbnYuZ2V0KCJTVVBBQkFTRV9VUkwiKSE7CmNvbnN0IEFOT05fS0VZID0gRGVuby5lbnYuZ2V0
KCJTVVBBQkFTRV9BTk9OX0tFWSIpITsKY29uc3QgU0VDUkVUID0gRGVuby5lbnYuZ2V0KCJWRVpF
RVRBX1NNU19TRUNSRVQiKTsKY29uc3QgUFVCTElDX1VSTCA9IChEZW5vLmVudi5nZXQoIlBVQkxJ
Q19BUElfVVJMIikgfHwgImh0dHBzOi8vYXBpLnN3bndjbGluaWNzLmNvbSIpLnJlcGxhY2UoL1wv
JC8sICIiKTsKY29uc3QgQ09SUyA9IHsKICAiQWNjZXNzLUNvbnRyb2wtQWxsb3ctT3JpZ2luIjog
IioiLAogICJBY2Nlc3MtQ29udHJvbC1BbGxvdy1IZWFkZXJzIjogImF1dGhvcml6YXRpb24sIHgt
Y2xpZW50LWluZm8sIGFwaWtleSwgY29udGVudC10eXBlIiwKICAiQWNjZXNzLUNvbnRyb2wtQWxs
b3ctTWV0aG9kcyI6ICJQT1NULCBPUFRJT05TIiwKfTsKZnVuY3Rpb24gc2VydmljZUtleSgpOiBz
dHJpbmcgfCBudWxsIHsKICBjb25zdCByYXcgPSBEZW5vLmVudi5nZXQoIlNVUEFCQVNFX1NFQ1JF
VF9LRVlTIik7CiAgaWYgKHJhdykgeyB0cnkgeyBjb25zdCBwID0gSlNPTi5wYXJzZShyYXcpOyBp
ZiAodHlwZW9mIHA/LmRlZmF1bHQgPT09ICJzdHJpbmciICYmIHAuZGVmYXVsdCkgcmV0dXJuIHAu
ZGVmYXVsdDsgfSBjYXRjaCB7IC8qIGxlZ2FjeSAqLyB9IH0KICByZXR1cm4gRGVuby5lbnYuZ2V0
KCJTVVBBQkFTRV9TRVJWSUNFX1JPTEVfS0VZIikgfHwgbnVsbDsKfQpjb25zdCBqc29uID0gKGI6
IHVua25vd24sIHMgPSAyMDApID0+IG5ldyBSZXNwb25zZShKU09OLnN0cmluZ2lmeShiKSwgeyBz
dGF0dXM6IHMsIGhlYWRlcnM6IHsgLi4uQ09SUywgIkNvbnRlbnQtVHlwZSI6ICJhcHBsaWNhdGlv
bi9qc29uIiwgIkNhY2hlLUNvbnRyb2wiOiAibm8tc3RvcmUiIH0gfSk7CmFzeW5jIGZ1bmN0aW9u
IHNoYTI1Nih0ZXh0OiBzdHJpbmcpIHsKICBjb25zdCBidWYgPSBhd2FpdCBjcnlwdG8uc3VidGxl
LmRpZ2VzdCgiU0hBLTI1NiIsIG5ldyBUZXh0RW5jb2RlcigpLmVuY29kZSgic3dudy1zZWNyZXQt
cmV2ZWFsOiIgKyB0ZXh0KSk7CiAgcmV0dXJuIEFycmF5LmZyb20obmV3IFVpbnQ4QXJyYXkoYnVm
KSkubWFwKCh4KSA9PiB4LnRvU3RyaW5nKDE2KS5wYWRTdGFydCgyLCAiMCIpKS5qb2luKCIiKTsK
fQoKRGVuby5zZXJ2ZShhc3luYyAocmVxKSA9PiB7CiAgaWYgKHJlcS5tZXRob2QgPT09ICJPUFRJ
T05TIikgcmV0dXJuIG5ldyBSZXNwb25zZShudWxsLCB7IGhlYWRlcnM6IENPUlMgfSk7CiAgaWYg
KHJlcS5tZXRob2QgIT09ICJQT1NUIikgcmV0dXJuIGpzb24oeyBvazogZmFsc2UsIGVycm9yOiAi
UE9TVCBvbmx5IiB9LCA0MDUpOwogIGNvbnN0IGF1dGggPSByZXEuaGVhZGVycy5nZXQoIkF1dGhv
cml6YXRpb24iKSB8fCAiIjsKICBpZiAoIWF1dGgpIHJldHVybiBqc29uKHsgb2s6IGZhbHNlLCBl
cnJvcjogItiz2KzZkdmEINin2YTYr9iu2YjZhCDYp9mE2KPZiNmEIiB9LCA0MDEpOwogIGNvbnN0
IGtleSA9IHNlcnZpY2VLZXkoKTsKICBpZiAoIWtleSB8fCAhU0VDUkVUKSByZXR1cm4ganNvbih7
IG9rOiBmYWxzZSwgZXJyb3I6ICLYp9mE2YXZgdiq2KfYrSDZhdi0INmF2KrYuNio2Lcg2LnZhNmJ
INin2YTYs9mK2LHZgdixIiB9LCA1MDApOwogIGNvbnN0IHVzZXIgPSBjcmVhdGVDbGllbnQoU1VQ
QUJBU0VfVVJMLCBBTk9OX0tFWSwgeyBnbG9iYWw6IHsgaGVhZGVyczogeyBBdXRob3JpemF0aW9u
OiBhdXRoIH0gfSwgYXV0aDogeyBwZXJzaXN0U2Vzc2lvbjogZmFsc2UgfSB9KTsKICBjb25zdCB7
IGRhdGE6IHUsIGVycm9yOiB1ZSB9ID0gYXdhaXQgdXNlci5hdXRoLmdldFVzZXIoKTsKICBpZiAo
dWUgfHwgIXU/LnVzZXIpIHJldHVybiBqc29uKHsgb2s6IGZhbHNlLCBlcnJvcjogItiz2KzZkdmE
INin2YTYr9iu2YjZhCDYp9mE2KPZiNmEIiB9LCA0MDEpOwogIGNvbnN0IGRiID0gY3JlYXRlQ2xp
ZW50KFNVUEFCQVNFX1VSTCwga2V5LCB7IGF1dGg6IHsgcGVyc2lzdFNlc3Npb246IGZhbHNlIH0g
fSk7CiAgY29uc3QgeyBkYXRhOiBtZSB9ID0gYXdhaXQgZGIuZnJvbSgiYWRtaW5zIikuc2VsZWN0
KCJpZCwgcm9sZSwgYWN0aXZlIikuZXEoInVzZXJfaWQiLCB1LnVzZXIuaWQpLm1heWJlU2luZ2xl
KCk7CiAgaWYgKCFtZSB8fCAhbWUuYWN0aXZlIHx8IG1lLnJvbGUgIT09ICJzdXBlcl9hZG1pbiIp
IHJldHVybiBqc29uKHsgb2s6IGZhbHNlLCBlcnJvcjogItin2YTZhdmB2KrYp9itINiv2Ycg2YTZ
hNiz2YjYqNixINij2K/ZhdmGINio2LMiIH0sIDQwMyk7CiAgY29uc3QgaXAgPSAocmVxLmhlYWRl
cnMuZ2V0KCJ4LWZvcndhcmRlZC1mb3IiKSB8fCAiIikuc3BsaXQoIiwiKVswXS50cmltKCk7CiAg
Y29uc3QgeyBkYXRhOiBsb2csIGVycm9yOiBsZSB9ID0gYXdhaXQgZGIucnBjKCJzZWNyZXRfcmV2
ZWFsX2xvZyIsIHsKICAgIHBfYWRtaW46IG1lLmlkLCBwX2tleTogIlZFWkVFVEFfU01TX1NFQ1JF
VCIsIHBfdXNlcl9hZ2VudDogKHJlcS5oZWFkZXJzLmdldCgidXNlci1hZ2VudCIpIHx8ICIiKS5z
bGljZSgwLCAzMDApLCBwX2lwX2hhc2g6IGlwID8gYXdhaXQgc2hhMjU2KGlwKSA6IG51bGwsCiAg
fSk7CiAgaWYgKGxlKSByZXR1cm4ganNvbih7IG9rOiBmYWxzZSwgZXJyb3I6ICLZhdinINmC2K/Y
sdiq2LQg2KPYs9is2ZHZhCDYp9mE2LnYsdi2IOKAlCDYrNix2ZHYqCDYqtin2YbZiiIgfSwgNTAw
KTsKICBpZiAoIWxvZz8ub2spIHJldHVybiBqc29uKHsgb2s6IGZhbHNlLCBlcnJvcjogbG9nPy5l
cnJvciA9PT0gImxpbWl0IiA/ICLYp9iq2LnYsdi2IDMg2YXYsdin2Kog2KfZhNmG2YfYp9ix2K/Z
hyDigJQg2KzYsdmR2Kgg2KjZg9ix2KkiIDogItin2YTZhdmB2KrYp9itINiv2Ycg2YTZhNiz2YjY
qNixINij2K/ZhdmGINio2LMiIH0sIGxvZz8uZXJyb3IgPT09ICJsaW1pdCIgPyA0MjkgOiA0MDMp
OwogIHJldHVybiBqc29uKHsKICAgIG9rOiB0cnVlLAogICAgaGVhZGVyc19saW5lOiBKU09OLnN0
cmluZ2lmeSh7ICJYLVZlemVldGEtU21zLVNlY3JldCI6IFNFQ1JFVCB9KSwKICAgIHdlYmhvb2tf
dXJsOiBQVUJMSUNfVVJMICsgIi9mdW5jdGlvbnMvdjEvdmV6ZWV0YS1zbXMtaW5nZXN0IiwKICAg
IGxlZnRfdG9kYXk6IGxvZy5sZWZ0LAogICAgc2Vjb25kczogNjAsCiAgfSk7Cn0pOwo=
B64
GOT=$(md5sum "$TMP/index.ts" | cut -d' ' -f1); [ "$GOT" = "$WANT" ] || die "embedded file md5 $GOT ≠ $WANT"
[ -n "$(docker exec "$C" printenv VEZEETA_SMS_SECRET 2>/dev/null || true)" ] || die "the container has no VEZEETA_SMS_SECRET — run vezeeta-sms-ingest-edge.sh first"
[ -n "$(docker exec "$C" printenv SUPABASE_ANON_KEY 2>/dev/null || true)" ] || die "the container has no SUPABASE_ANON_KEY"
log "pre-flight OK · md5 $GOT · functions dir $DIR · container $C · VEZEETA_SMS_SECRET present"

# ---------- backup + write + restart ----------
mkdir -p "$BACKUPS"; chmod 700 "$BACKUPS"
BK=$BACKUPS/$FN-$(date +%Y%m%d-%H%M%S); mkdir -p "$BK"; chmod 700 "$BK"; log "backup dir: $BK"
[ -d "$DIR/$FN" ] && cp -a "$DIR/$FN" "$BK/$FN.old"
mkdir -p "$DIR/$FN"; install -m 0644 "$TMP/index.ts" "$DIR/$FN/index.ts"
[ "$(md5sum "$DIR/$FN/index.ts" | cut -d' ' -f1)" = "$WANT" ] || die "written md5 mismatch — roll back with: --rollback $BK"
log "wrote $DIR/$FN/index.ts"
restart; log "restarted $C"

# ---------- checks ----------
URL="$API/functions/v1/$FN"; CODE=000
for i in $(seq 1 20); do CODE=$(curl -s -o /dev/null -w '%{http_code}' -A swnw-deploy-check -X OPTIONS "$URL" -H 'Origin: https://mohamedabdelaalhub.github.io' -H 'Access-Control-Request-Method: POST' || true); case "$CODE" in 200|204) break;; esac; sleep 2; done
case "$CODE" in 200|204) log "OPTIONS → $CODE ✓";; *) die "OPTIONS answered $CODE — roll back with: --rollback $BK";; esac
CODE=$(curl -s -o /dev/null -w '%{http_code}' -A swnw-deploy-check -X POST "$URL" -H 'Content-Type: application/json' -d '{}' || true)
[ "$CODE" = 401 ] || die "POST without a login answered $CODE (want 401) — roll back with: --rollback $BK"; log "POST without a login → 401 ✓"
CODE=$(curl -s -o /dev/null -w '%{http_code}' -A swnw-deploy-check -X POST "$URL" -H 'Content-Type: application/json' -H 'Authorization: Bearer not-a-real-token' -d '{}' || true)
[ "$CODE" = 401 ] || die "POST with a made-up token answered $CODE (want 401) — roll back with: --rollback $BK"; log "POST with a made-up token → 401 ✓"
log "DONE. The super admin opens «المستخدمون والصلاحيات» → «مفاتيح الأجهزة» → «اعرض المفتاح». Backup: $BK"
