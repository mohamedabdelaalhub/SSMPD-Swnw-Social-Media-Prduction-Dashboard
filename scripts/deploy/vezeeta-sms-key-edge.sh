#!/usr/bin/env bash
# Deploy edge function «vezeeta-sms-key» («كارت مفتاح فيزيتا», owner 2026-12-06) to the self-hosted Supabase, AFTER migration
# 20261206240000_secret_reveals is applied (the function calls public.secret_reveal_log). No new secret: it reads VEZEETA_SMS_SECRET,
# which vezeeta-sms.env already gives the functions container (scripts/deploy/vezeeta-sms-ingest-edge.sh).
# Runs as the server user «swnw» (has docker) — NO sudo:
#   FUNCTIONS_DIR=/home/swnw/selfhost/supabase/volumes/functions CONTAINER=supabase-edge-functions bash vezeeta-sms-key-edge.sh
#   … bash vezeeta-sms-key-edge.sh --rollback DIR    # undo (DIR = the backup folder the deploy printed)
# Steps: pre-flight (embedded index.ts md5 80ddefedb52e64817311a536b1ea3d86; the container already has VEZEETA_SMS_SECRET and SUPABASE_ANON_KEY — compared
# to empty only, never printed) → backup to /home/swnw/swnw-deploy-backups/vezeeta-sms-key-<ts>/ (0700) → write
# volumes/functions/vezeeta-sms-key/index.ts → restart the functions container (no env change, so a restart is enough) → checks:
# OPTIONS → 200/204; POST without a login → 401; POST with a made-up token → 401. The function itself checks the user's JWT and the
# super admin role, so it works whether or not the gateway checks the JWT. Nothing is revealed and nothing is logged by the checks.
set -euo pipefail
WANT=80ddefedb52e64817311a536b1ea3d86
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
c3NldHMvanMvcmVjZXB0aW9uL3JlY2VwdGlvbi12ZXplZXRhLWtleS5qcykuCgpjb25zdCBTVVBB
QkFTRV9VUkwgPSBEZW5vLmVudi5nZXQoIlNVUEFCQVNFX1VSTCIpITsKY29uc3QgQU5PTl9LRVkg
PSBEZW5vLmVudi5nZXQoIlNVUEFCQVNFX0FOT05fS0VZIikhOwpjb25zdCBTRUNSRVQgPSBEZW5v
LmVudi5nZXQoIlZFWkVFVEFfU01TX1NFQ1JFVCIpOwpjb25zdCBQVUJMSUNfVVJMID0gKERlbm8u
ZW52LmdldCgiUFVCTElDX0FQSV9VUkwiKSB8fCAiaHR0cHM6Ly9hcGkuc3dud2NsaW5pY3MuY29t
IikucmVwbGFjZSgvXC8kLywgIiIpOwpjb25zdCBDT1JTID0gewogICJBY2Nlc3MtQ29udHJvbC1B
bGxvdy1PcmlnaW4iOiAiKiIsCiAgIkFjY2Vzcy1Db250cm9sLUFsbG93LUhlYWRlcnMiOiAiYXV0
aG9yaXphdGlvbiwgeC1jbGllbnQtaW5mbywgYXBpa2V5LCBjb250ZW50LXR5cGUiLAogICJBY2Nl
c3MtQ29udHJvbC1BbGxvdy1NZXRob2RzIjogIlBPU1QsIE9QVElPTlMiLAp9OwpmdW5jdGlvbiBz
ZXJ2aWNlS2V5KCk6IHN0cmluZyB8IG51bGwgewogIGNvbnN0IHJhdyA9IERlbm8uZW52LmdldCgi
U1VQQUJBU0VfU0VDUkVUX0tFWVMiKTsKICBpZiAocmF3KSB7IHRyeSB7IGNvbnN0IHAgPSBKU09O
LnBhcnNlKHJhdyk7IGlmICh0eXBlb2YgcD8uZGVmYXVsdCA9PT0gInN0cmluZyIgJiYgcC5kZWZh
dWx0KSByZXR1cm4gcC5kZWZhdWx0OyB9IGNhdGNoIHsgLyogbGVnYWN5ICovIH0gfQogIHJldHVy
biBEZW5vLmVudi5nZXQoIlNVUEFCQVNFX1NFUlZJQ0VfUk9MRV9LRVkiKSB8fCBudWxsOwp9CmNv
bnN0IGpzb24gPSAoYjogdW5rbm93biwgcyA9IDIwMCkgPT4gbmV3IFJlc3BvbnNlKEpTT04uc3Ry
aW5naWZ5KGIpLCB7IHN0YXR1czogcywgaGVhZGVyczogeyAuLi5DT1JTLCAiQ29udGVudC1UeXBl
IjogImFwcGxpY2F0aW9uL2pzb24iLCAiQ2FjaGUtQ29udHJvbCI6ICJuby1zdG9yZSIgfSB9KTsK
YXN5bmMgZnVuY3Rpb24gc2hhMjU2KHRleHQ6IHN0cmluZykgewogIGNvbnN0IGJ1ZiA9IGF3YWl0
IGNyeXB0by5zdWJ0bGUuZGlnZXN0KCJTSEEtMjU2IiwgbmV3IFRleHRFbmNvZGVyKCkuZW5jb2Rl
KCJzd253LXNlY3JldC1yZXZlYWw6IiArIHRleHQpKTsKICByZXR1cm4gQXJyYXkuZnJvbShuZXcg
VWludDhBcnJheShidWYpKS5tYXAoKHgpID0+IHgudG9TdHJpbmcoMTYpLnBhZFN0YXJ0KDIsICIw
IikpLmpvaW4oIiIpOwp9CgpEZW5vLnNlcnZlKGFzeW5jIChyZXEpID0+IHsKICBpZiAocmVxLm1l
dGhvZCA9PT0gIk9QVElPTlMiKSByZXR1cm4gbmV3IFJlc3BvbnNlKG51bGwsIHsgaGVhZGVyczog
Q09SUyB9KTsKICBpZiAocmVxLm1ldGhvZCAhPT0gIlBPU1QiKSByZXR1cm4ganNvbih7IG9rOiBm
YWxzZSwgZXJyb3I6ICJQT1NUIG9ubHkiIH0sIDQwNSk7CiAgY29uc3QgYXV0aCA9IHJlcS5oZWFk
ZXJzLmdldCgiQXV0aG9yaXphdGlvbiIpIHx8ICIiOwogIGlmICghYXV0aCkgcmV0dXJuIGpzb24o
eyBvazogZmFsc2UsIGVycm9yOiAi2LPYrNmR2YQg2KfZhNiv2K7ZiNmEINin2YTYo9mI2YQiIH0s
IDQwMSk7CiAgY29uc3Qga2V5ID0gc2VydmljZUtleSgpOwogIGlmICgha2V5IHx8ICFTRUNSRVQp
IHJldHVybiBqc29uKHsgb2s6IGZhbHNlLCBlcnJvcjogItin2YTZhdmB2KrYp9itINmF2LQg2YXY
qti42KjYtyDYudmE2Ykg2KfZhNiz2YrYsdmB2LEiIH0sIDUwMCk7CiAgY29uc3QgdXNlciA9IGNy
ZWF0ZUNsaWVudChTVVBBQkFTRV9VUkwsIEFOT05fS0VZLCB7IGdsb2JhbDogeyBoZWFkZXJzOiB7
IEF1dGhvcml6YXRpb246IGF1dGggfSB9LCBhdXRoOiB7IHBlcnNpc3RTZXNzaW9uOiBmYWxzZSB9
IH0pOwogIGNvbnN0IHsgZGF0YTogdSwgZXJyb3I6IHVlIH0gPSBhd2FpdCB1c2VyLmF1dGguZ2V0
VXNlcigpOwogIGlmICh1ZSB8fCAhdT8udXNlcikgcmV0dXJuIGpzb24oeyBvazogZmFsc2UsIGVy
cm9yOiAi2LPYrNmR2YQg2KfZhNiv2K7ZiNmEINin2YTYo9mI2YQiIH0sIDQwMSk7CiAgY29uc3Qg
ZGIgPSBjcmVhdGVDbGllbnQoU1VQQUJBU0VfVVJMLCBrZXksIHsgYXV0aDogeyBwZXJzaXN0U2Vz
c2lvbjogZmFsc2UgfSB9KTsKICBjb25zdCB7IGRhdGE6IG1lIH0gPSBhd2FpdCBkYi5mcm9tKCJh
ZG1pbnMiKS5zZWxlY3QoImlkLCByb2xlLCBhY3RpdmUiKS5lcSgidXNlcl9pZCIsIHUudXNlci5p
ZCkubWF5YmVTaW5nbGUoKTsKICBpZiAoIW1lIHx8ICFtZS5hY3RpdmUgfHwgbWUucm9sZSAhPT0g
InN1cGVyX2FkbWluIikgcmV0dXJuIGpzb24oeyBvazogZmFsc2UsIGVycm9yOiAi2KfZhNmF2YHY
qtin2K0g2K/ZhyDZhNmE2LPZiNio2LEg2KPYr9mF2YYg2KjYsyIgfSwgNDAzKTsKICBjb25zdCBp
cCA9IChyZXEuaGVhZGVycy5nZXQoIngtZm9yd2FyZGVkLWZvciIpIHx8ICIiKS5zcGxpdCgiLCIp
WzBdLnRyaW0oKTsKICBjb25zdCB7IGRhdGE6IGxvZywgZXJyb3I6IGxlIH0gPSBhd2FpdCBkYi5y
cGMoInNlY3JldF9yZXZlYWxfbG9nIiwgewogICAgcF9hZG1pbjogbWUuaWQsIHBfa2V5OiAiVkVa
RUVUQV9TTVNfU0VDUkVUIiwgcF91c2VyX2FnZW50OiAocmVxLmhlYWRlcnMuZ2V0KCJ1c2VyLWFn
ZW50IikgfHwgIiIpLnNsaWNlKDAsIDMwMCksIHBfaXBfaGFzaDogaXAgPyBhd2FpdCBzaGEyNTYo
aXApIDogbnVsbCwKICB9KTsKICBpZiAobGUpIHJldHVybiBqc29uKHsgb2s6IGZhbHNlLCBlcnJv
cjogItmF2Kcg2YLYr9ix2KrYtCDYo9iz2KzZkdmEINin2YTYudix2LYg4oCUINis2LHZkdioINiq
2KfZhtmKIiB9LCA1MDApOwogIGlmICghbG9nPy5vaykgcmV0dXJuIGpzb24oeyBvazogZmFsc2Us
IGVycm9yOiBsb2c/LmVycm9yID09PSAibGltaXQiID8gItin2KrYudix2LYgMyDZhdix2KfYqiDY
p9mE2YbZh9in2LHYr9mHIOKAlCDYrNix2ZHYqCDYqNmD2LHYqSIgOiAi2KfZhNmF2YHYqtin2K0g
2K/ZhyDZhNmE2LPZiNio2LEg2KPYr9mF2YYg2KjYsyIgfSwgbG9nPy5lcnJvciA9PT0gImxpbWl0
IiA/IDQyOSA6IDQwMyk7CiAgcmV0dXJuIGpzb24oewogICAgb2s6IHRydWUsCiAgICBoZWFkZXJz
X2xpbmU6IEpTT04uc3RyaW5naWZ5KHsgIlgtVmV6ZWV0YS1TbXMtU2VjcmV0IjogU0VDUkVUIH0p
LAogICAgd2ViaG9va191cmw6IFBVQkxJQ19VUkwgKyAiL2Z1bmN0aW9ucy92MS92ZXplZXRhLXNt
cy1pbmdlc3QiLAogICAgbGVmdF90b2RheTogbG9nLmxlZnQsCiAgICBzZWNvbmRzOiA2MCwKICB9
KTsKfSk7Cg==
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
