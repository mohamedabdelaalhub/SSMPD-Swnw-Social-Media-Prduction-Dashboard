#!/usr/bin/env bash
# Deploy edge function «vezeeta-sms-ingest» (PR #1184 «رسايل فيزيتا»; + اكشف / كلينيدو via ?src=, mig 20261206450000) to the self-hosted
# Supabase, AFTER migrations 20261206100000 and 20261206450000 are applied (the function calls the 5-argument vezeeta_sms_ingest).
# Re-running it on a server that already has the first version is safe: the key file and the env_file line are kept.
# Runs as the server user «swnw» (the bridge user, has docker) — NO sudo:
#   FUNCTIONS_DIR=/home/swnw/selfhost/supabase/volumes/functions CONTAINER=supabase-edge-functions bash vezeeta-sms-ingest-edge.sh
#   … bash vezeeta-sms-ingest-edge.sh --inspect          # read-only: what main/index.ts does with JWT, the env_file lines; changes nothing
#   … bash vezeeta-sms-ingest-edge.sh --rollback DIR     # undo (DIR = the backup folder the deploy printed)
# Env (optional): FUNCTIONS_DIR, STACK_DIR (default /home/swnw/selfhost/supabase), CONTAINER (auto), DB_CONTAINER (auto),
#                 SWNW_HOME (default /home/swnw), API (https://api.swnwclinics.com)
# Steps:
#  pre-flight (nothing written before all pass): embedded index.ts md5 e3643a4d923fd628c6c72dcaef5e2e55; python3 present;
#     $STACK/docker-compose.override.yml exists and has a «functions» service; main/index.ts exists; the JWT decision below is clear.
#  1) backup to /home/swnw/swnw-deploy-backups/<fn>-<ts>/ (0700); write volumes/functions/vezeeta-sms-ingest/index.ts.
#  2) verify_jwt (self-hosted has no per-function config.toml; volumes/functions/main/index.ts decides):
#     (a) main reads FUNCTIONS_JWT_REQUIRED and the container's value is a list of function names WITHOUT vezeeta-sms-ingest
#         → that list is the functions that require a JWT; ours is not on it → nothing to change;
#     (b) main reads VERIFY_JWT and the container has VERIFY_JWT=false (and no FUNCTIONS_JWT_REQUIRED list naming us) → nothing to change;
#     (c) main has a no-JWT list naming website-request-ingest exactly once → «vezeeta-sms-ingest» is added next to it (backup first);
#     (d) anything else → STOP with the JWT lines of main/index.ts printed. Nothing is changed globally.
#     The decision is then PROVEN by the check in 4: without the header the answer must be our own {"error":"UNAUTHORIZED"} (a gateway
#     JWT refusal looks different), and with the header it must be ok:true.
#  3) the secret: $STACK/vezeeta-sms.env (0600) = «VEZEETA_SMS_SECRET=<openssl rand -hex 24>» (kept if it already exists, re-run safe);
#     «vezeeta-sms.env» is added to the functions service's env_file list in docker-compose.override.yml (backup first; a scalar
#     env_file becomes a list; no env_file → one is added). The log shows the first 4 characters only.
#  4) the functions service is recreated (docker compose up -d --no-deps --force-recreate functions, from $STACK), then: the
#     container sees the secret (compared, never printed); POST without the header → 401 UNAUTHORIZED; POST with the header, text
#     «TEST», sender «TEST-DEPLOY» → ok:true; that test row is DELETED from public.vezeeta_sms (psql in the db container), so
#     reception never sees it.
#  5) --rollback DIR: the function folder, main/index.ts and the override go back; the service is recreated. vezeeta-sms.env is kept.
set -euo pipefail
WANT=e3643a4d923fd628c6c72dcaef5e2e55
FN=vezeeta-sms-ingest
API=${API:-https://api.swnwclinics.com}
SWNW_HOME=${SWNW_HOME:-/home/swnw}
BACKUPS=$SWNW_HOME/swnw-deploy-backups
log(){ printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die(){ log "STOP: $*"; exit 1; }
command -v docker >/dev/null || die "docker not found for $(id -un)"
docker ps >/dev/null 2>&1 || die "$(id -un) cannot use docker"

find_dir(){
  if [ -n "${FUNCTIONS_DIR:-}" ]; then echo "$FUNCTIONS_DIR"; return; fi
  for d in /home/swnw/selfhost/supabase/volumes/functions /opt/supabase/docker/volumes/functions /srv/supabase/docker/volumes/functions; do
    [ -d "$d/main" ] && { echo "$d"; return; }
  done
}
find_container(){
  if [ -n "${CONTAINER:-}" ]; then echo "$CONTAINER"; return; fi
  docker ps --format '{{.Names}} {{.Image}}' 2>/dev/null | awk '/edge-runtime|edge-functions/ {print $1; exit}'
}
find_db(){
  if [ -n "${DB_CONTAINER:-}" ]; then echo "$DB_CONTAINER"; return; fi
  docker ps --format '{{.Names}} {{.Image}}' 2>/dev/null | awk '$1 ~ /supabase-db|-db-|_db_/ || $2 ~ /supabase\/postgres/ {print $1; exit}'
}
compose_service(){ docker inspect -f '{{ index .Config.Labels "com.docker.compose.service" }}' "$1" 2>/dev/null || true; }
compose(){ (cd "$STACK" && if docker compose version >/dev/null 2>&1; then docker compose "$@"; else docker-compose "$@"; fi); }
recreate(){
  local svc; svc=$(compose_service "$C"); svc=${svc:-functions}
  compose up -d --no-deps --force-recreate "$svc" >/dev/null; log "recreated service $svc (env reloaded)"
  local i; for i in $(seq 1 40); do C2=$(find_container || true); [ -n "$C2" ] && docker exec "$C2" true 2>/dev/null && { C=$C2; return 0; }; sleep 1; done
  die "edge-functions container did not come back"
}
jwt_lines(){ grep -n -i -E 'jwt|verify' "$MAIN" | head -40 || true; }

DIR=$(find_dir); [ -n "$DIR" ] || die "functions dir not found (set FUNCTIONS_DIR=/path/to/volumes/functions)"
STACK=${STACK_DIR:-/home/swnw/selfhost/supabase}
[ -f "$STACK/docker-compose.yml" ] || [ -f "$STACK/docker-compose.yaml" ] || die "no docker-compose.yml in $STACK (set STACK_DIR)"
OV=$STACK/docker-compose.override.yml; [ -f "$OV" ] || OV=$STACK/docker-compose.override.yaml
ENVF=$STACK/vezeeta-sms.env
C=$(find_container || true); [ -n "$C" ] || die "edge-runtime container not found (set CONTAINER=name)"
MAIN="$DIR/main/index.ts"; [ -f "$MAIN" ] || die "$MAIN not found"
VJ=$(docker exec "$C" printenv VERIFY_JWT 2>/dev/null || true)
FJR=$(docker exec "$C" printenv FUNCTIONS_JWT_REQUIRED 2>/dev/null || true)

if [ "${1:-}" = "--inspect" ]; then
  log "functions dir $DIR · stack $STACK · container $C · override $OV"
  log "VERIFY_JWT='$VJ' · FUNCTIONS_JWT_REQUIRED='$FJR'"
  log "main/index.ts JWT lines:"; jwt_lines
  log "override env_file lines:"; grep -n -E 'env_file|^[[:space:]]*-[[:space:]]*[^[:space:]]+\.env|^[[:space:]]{0,4}[a-z_-]+:[[:space:]]*$' "$OV" 2>/dev/null || echo "(no override)"
  exit 0
fi

if [ "${1:-}" = "--rollback" ]; then
  BK=${2:?backup dir}; [ -d "$BK" ] || die "no backup dir $BK"
  if [ -d "$BK/$FN.old" ]; then rm -rf "$DIR/$FN"; cp -a "$BK/$FN.old" "$DIR/$FN"; log "restored the previous $FN"; else rm -rf "$DIR/$FN"; log "removed $DIR/$FN"; fi
  [ -f "$BK/main.index.ts" ] && { cp -a "$BK/main.index.ts" "$MAIN"; log "restored main/index.ts"; }
  [ -f "$BK/override.bak" ] && { cp -a "$BK/override.bak" "$(cat "$BK/override.path")"; log "restored $(cat "$BK/override.path")"; }
  recreate; log "rollback done ($ENVF kept)"; exit 0
fi

# ---------- pre-flight (nothing is written before all of it passes) ----------
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
base64 -d > "$TMP/index.ts" <<'B64'
aW1wb3J0ICJqc3I6QHN1cGFiYXNlL2Z1bmN0aW9ucy1qcy9lZGdlLXJ1bnRpbWUuZC50cyI7CmltcG9ydCB7IGNyZWF0ZUNsaWVudCB9IGZyb20gIm5wbTpAc3VwYWJhc2Uvc3VwYWJhc2UtanNAMiI7CgovLyDCq9ix2LPYp9mK2YQg2YHZitiy2YrYqtinwrsgKG93bmVyIDIwMjYtMTItMDYpLiBUaGUgY2VudGVyJ3MgQW5kcm9pZCBwaG9uZSBydW5zIMKrU01TIHRvIFVSTCBGb3J3YXJkZXLCuyAoZG9jcy9WRVpFRVRBLVNNUy5tZCk6IGV2ZXJ5IFNNUyBmcm9tCi8vIFZlemVldGEgaXMgcG9zdGVkIGhlcmUgd2l0aCB0aGUgaGVhZGVyIFgtVmV6ZWV0YS1TbXMtU2VjcmV0IChFZGdlIHNlY3JldCBWRVpFRVRBX1NNU19TRUNSRVQpLiBNYWNoaW5lLXRvLW1hY2hpbmUsIG5vIHVzZXIgSldULgovLyBCb2R5ICh0aGUgYXBwJ3MgSlNPTiB0ZW1wbGF0ZSk6IHsiZnJvbSI6IiVmcm9tJSIsInRleHQiOiIldGV4dCUiLCJzZW50U3RhbXAiOiVzZW50U3RhbXAlLCJyZWNlaXZlZFN0YW1wIjolcmVjZWl2ZWRTdGFtcCUsInNpbSI6IiVzaW0lIn0uCi8vIE9wdGlvbmFsIEVkZ2Ugc2VjcmV0IFZFWkVFVEFfU01TX1NFTkRFUlMgPSBjb21tYSBsaXN0IG9mIGFsbG93ZWQgc2VuZGVyIG5hbWVzIChjYXNlLWluc2Vuc2l0aXZlKS4gQW55IG90aGVyIHNlbmRlciBpcyBhbnN3ZXJlZAovLyBvayBhbmQgc3RvcmVkIG5vd2hlcmUgKHRoZSBwaG9uZSBmaWx0ZXIgaXMgdGhlIGZpcnN0IGdhdGU7IHRoaXMgaXMgdGhlIHNlY29uZCkuCi8vIFN0b3JlcyB0aGUgU01TIGFzIGl0IGNhbWUgKHB1YmxpYy52ZXplZXRhX3Ntc19pbmdlc3QsIGlkZW1wb3RlbnQgb24gYSBzaGEtMjU2IG9mIHNlbmRlciB8IHRleHQgfCBzZW50IHRpbWUpLiBOZXZlciBsb2dzIHRoZSB0ZXh0LgovLyDCq9mB2YrYstmK2KrYpyArINin2YPYtNmBICsg2YPZhNmK2YbZitiv2YjCuyAobWlnIDIwMjYxMjA2NDUwMDAwKTogb25lIGFwcCBydWxlIHBlciBwbGF0Zm9ybSBzZW5kZXIsIHNhbWUgVVJMICsgP3NyYz12ZXplZXRhIHwgYWtzaGVmIHwgY2xpbmlkdQovLyAoYWxzbyAic291cmNlIiBpbiB0aGUgYm9keSk7IG5vbmUgPSB2ZXplZXRhLiBTYW1lIGtleSBmb3IgYWxsIHRocmVlLgoKY29uc3QgU0VDUkVUID0gRGVuby5lbnYuZ2V0KCJWRVpFRVRBX1NNU19TRUNSRVQiKTsKY29uc3QgU0VOREVSUyA9IChEZW5vLmVudi5nZXQoIlZFWkVFVEFfU01TX1NFTkRFUlMiKSB8fCAiIikuc3BsaXQoIiwiKS5tYXAoKHMpID0+IHMudHJpbSgpLnRvTG93ZXJDYXNlKCkpLmZpbHRlcihCb29sZWFuKTsKY29uc3QgTUFYX0JPRFkgPSA4MDAwOwpjb25zdCBTT1VSQ0VTOiBSZWNvcmQ8c3RyaW5nLCBzdHJpbmc+ID0geyB2ZXplZXRhOiAidmV6ZWV0YSIsIGFrc2hlZjogImFrc2hlZiIsIGVrc2hlZjogImFrc2hlZiIsIGNsaW5pZHU6ICJjbGluaWR1IiwgY2xpbmlkbzogImNsaW5pZHUiIH07CgpmdW5jdGlvbiBzZXJ2aWNlS2V5KCk6IHN0cmluZyB8IG51bGwgewogIGNvbnN0IHJhdyA9IERlbm8uZW52LmdldCgiU1VQQUJBU0VfU0VDUkVUX0tFWVMiKTsKICBpZiAocmF3KSB7IHRyeSB7IGNvbnN0IHAgPSBKU09OLnBhcnNlKHJhdyk7IGlmICh0eXBlb2YgcD8uZGVmYXVsdCA9PT0gInN0cmluZyIgJiYgcC5kZWZhdWx0KSByZXR1cm4gcC5kZWZhdWx0OyB9IGNhdGNoIHsgLyogbGVnYWN5ICovIH0gfQogIHJldHVybiBEZW5vLmVudi5nZXQoIlNVUEFCQVNFX1NFUlZJQ0VfUk9MRV9LRVkiKSB8fCBudWxsOwp9CmNvbnN0IGpzb24gPSAoYjogdW5rbm93biwgcyA9IDIwMCkgPT4gbmV3IFJlc3BvbnNlKEpTT04uc3RyaW5naWZ5KGIpLCB7IHN0YXR1czogcywgaGVhZGVyczogeyAiQ29udGVudC1UeXBlIjogImFwcGxpY2F0aW9uL2pzb24iIH0gfSk7CmZ1bmN0aW9uIHNhZmVFcXVhbChhOiBzdHJpbmcsIGI6IHN0cmluZykgewogIGlmIChhLmxlbmd0aCAhPT0gYi5sZW5ndGgpIHJldHVybiBmYWxzZTsKICBsZXQgZCA9IDA7IGZvciAobGV0IGkgPSAwOyBpIDwgYS5sZW5ndGg7IGkrKykgZCB8PSBhLmNoYXJDb2RlQXQoaSkgXiBiLmNoYXJDb2RlQXQoaSk7CiAgcmV0dXJuIGQgPT09IDA7Cn0KYXN5bmMgZnVuY3Rpb24gc2hhMjU2KHRleHQ6IHN0cmluZykgewogIGNvbnN0IGJ1ZiA9IGF3YWl0IGNyeXB0by5zdWJ0bGUuZGlnZXN0KCJTSEEtMjU2IiwgbmV3IFRleHRFbmNvZGVyKCkuZW5jb2RlKCJzd253LXZlemVldGEtc21zOiIgKyB0ZXh0KSk7CiAgcmV0dXJuIEFycmF5LmZyb20obmV3IFVpbnQ4QXJyYXkoYnVmKSkubWFwKCh4KSA9PiB4LnRvU3RyaW5nKDE2KS5wYWRTdGFydCgyLCAiMCIpKS5qb2luKCIiKTsKfQpmdW5jdGlvbiBzdGFtcCh2OiB1bmtub3duKTogc3RyaW5nIHwgbnVsbCB7CiAgY29uc3QgbiA9IHR5cGVvZiB2ID09PSAibnVtYmVyIiA/IHYgOiB0eXBlb2YgdiA9PT0gInN0cmluZyIgJiYgL15cZHsxMCwxM30kLy50ZXN0KHYpID8gTnVtYmVyKHYpIDogTmFOOwogIGlmICghTnVtYmVyLmlzRmluaXRlKG4pKSByZXR1cm4gbnVsbDsKICBjb25zdCBkID0gbmV3IERhdGUobiA8IDFlMTIgPyBuICogMTAwMCA6IG4pOwogIHJldHVybiBpc05hTihkLmdldFRpbWUoKSkgPyBudWxsIDogZC50b0lTT1N0cmluZygpOwp9CgpEZW5vLnNlcnZlKGFzeW5jIChyZXEpID0+IHsKICBpZiAocmVxLm1ldGhvZCAhPT0gIlBPU1QiKSByZXR1cm4ganNvbih7IG9rOiBmYWxzZSwgZXJyb3I6ICJQT1NUIG9ubHkiIH0sIDQwNSk7CiAgaWYgKCFTRUNSRVQpIHJldHVybiBqc29uKHsgb2s6IGZhbHNlLCBlcnJvcjogIk1JU0NPTkZJR1VSRUQiIH0sIDUwMCk7CiAgaWYgKCFzYWZlRXF1YWwocmVxLmhlYWRlcnMuZ2V0KCJYLVZlemVldGEtU21zLVNlY3JldCIpIHx8ICIiLCBTRUNSRVQpKSByZXR1cm4ganNvbih7IG9rOiBmYWxzZSwgZXJyb3I6ICJVTkFVVEhPUklaRUQiIH0sIDQwMSk7CiAgY29uc3QgcmF3ID0gYXdhaXQgcmVxLnRleHQoKTsKICBpZiAocmF3Lmxlbmd0aCA+IE1BWF9CT0RZKSByZXR1cm4ganNvbih7IG9rOiBmYWxzZSwgZXJyb3I6ICJ0b29fbGFyZ2UiIH0sIDQxMyk7CiAgbGV0IGI6IFJlY29yZDxzdHJpbmcsIHVua25vd24+IHwgbnVsbCA9IG51bGw7CiAgdHJ5IHsgYiA9IEpTT04ucGFyc2UocmF3KTsgfSBjYXRjaCB7IGIgPSBudWxsOyB9CiAgaWYgKCFiIHx8IHR5cGVvZiBiICE9PSAib2JqZWN0IiB8fCBBcnJheS5pc0FycmF5KGIpKSByZXR1cm4ganNvbih7IG9rOiBmYWxzZSwgZXJyb3I6ICJpbnZhbGlkX2pzb24iIH0sIDQwMCk7CiAgY29uc3QgZnJvbSA9IFN0cmluZyhiLmZyb20gPz8gIiIpLnRyaW0oKS5zbGljZSgwLCA2MCksIHRleHQgPSBTdHJpbmcoYi50ZXh0ID8/ICIiKS50cmltKCk7CiAgaWYgKCFmcm9tIHx8ICF0ZXh0KSByZXR1cm4ganNvbih7IG9rOiBmYWxzZSwgZXJyb3I6ICJpbnZhbGlkIiB9LCA0MDApOwogIGlmIChTRU5ERVJTLmxlbmd0aCAmJiAhU0VOREVSUy5pbmNsdWRlcyhmcm9tLnRvTG93ZXJDYXNlKCkpKSByZXR1cm4ganNvbih7IG9rOiB0cnVlLCBza2lwcGVkOiB0cnVlIH0pOwogIGNvbnN0IHJhd1NyYyA9IFN0cmluZyhuZXcgVVJMKHJlcS51cmwpLnNlYXJjaFBhcmFtcy5nZXQoInNyYyIpIHx8IGIuc291cmNlIHx8ICJ2ZXplZXRhIikudHJpbSgpLnRvTG93ZXJDYXNlKCk7CiAgY29uc3Qgc291cmNlID0gT2JqZWN0LnByb3RvdHlwZS5oYXNPd25Qcm9wZXJ0eS5jYWxsKFNPVVJDRVMsIHJhd1NyYykgPyBTT1VSQ0VTW3Jhd1NyY10gOiBudWxsOwogIGlmICghc291cmNlKSByZXR1cm4ganNvbih7IG9rOiBmYWxzZSwgZXJyb3I6ICJpbnZhbGlkX3NvdXJjZSIgfSwgNDAwKTsKICBjb25zdCBzZW50ID0gc3RhbXAoYi5zZW50U3RhbXApIHx8IHN0YW1wKGIucmVjZWl2ZWRTdGFtcCk7CiAgY29uc3QgYXJncyA9IHsgcF9rZXk6IGF3YWl0IHNoYTI1Nihmcm9tICsgInwiICsgdGV4dCArICJ8IiArIChzZW50IHx8ICIiKSksIHBfc2VuZGVyOiBmcm9tLCBwX2JvZHk6IHRleHQuc2xpY2UoMCwgMjAwMCksIHBfc2VudF9hdDogc2VudCwgcF9zb3VyY2U6IHNvdXJjZSB9OwogIGNvbnN0IGtleSA9IHNlcnZpY2VLZXkoKTsgaWYgKCFrZXkpIHJldHVybiBqc29uKHsgb2s6IGZhbHNlLCBlcnJvcjogIk1JU0NPTkZJR1VSRUQiIH0sIDUwMCk7CiAgY29uc3QgZGIgPSBjcmVhdGVDbGllbnQoRGVuby5lbnYuZ2V0KCJTVVBBQkFTRV9VUkwiKSEsIGtleSwgeyBhdXRoOiB7IHBlcnNpc3RTZXNzaW9uOiBmYWxzZSB9IH0pOwogIGNvbnN0IHsgZGF0YSwgZXJyb3IgfSA9IGF3YWl0IGRiLnJwYygidmV6ZWV0YV9zbXNfaW5nZXN0IiwgYXJncyk7CiAgaWYgKGVycm9yKSByZXR1cm4ganNvbih7IG9rOiBmYWxzZSwgZXJyb3I6ICJpbmdlc3RfZmFpbGVkIiB9LCA1MDApOwogIGlmICghZGF0YT8ub2spIHJldHVybiBqc29uKHsgb2s6IGZhbHNlLCBlcnJvcjogZGF0YT8uZXJyb3IgfHwgImludmFsaWQiIH0sIGRhdGE/LmVycm9yID09PSAicmF0ZV9saW1pdGVkIiA/IDQyOSA6IDQwMCk7CiAgcmV0dXJuIGpzb24oeyBvazogdHJ1ZSwgY3JlYXRlZDogISFkYXRhLmNyZWF0ZWQgfSk7Cn0pOwo=
B64
GOT=$(md5sum "$TMP/index.ts" | cut -d' ' -f1); [ "$GOT" = "$WANT" ] || die "embedded file md5 $GOT ≠ $WANT"
log "embedded index.ts md5 OK ($GOT) · functions dir $DIR · stack $STACK · container $C"
command -v python3 >/dev/null || die "python3 is needed to edit $OV safely"
[ -f "$OV" ] || die "no docker-compose.override.yml in $STACK"
python3 - "$OV" <<'PY' || die "no «functions» service in $OV"
import re,sys
L=open(sys.argv[1]).read().split('\n')
sys.exit(0 if any(re.match(r'^(\s+)functions:\s*(#.*)?$',l) for l in L) else 1)
PY
# the JWT decision
JWT_ACT=""
if grep -q "FUNCTIONS_JWT_REQUIRED" "$MAIN" && printf '%s' "$FJR" | grep -qE '^[[:space:]]*[a-z0-9_-]+([[:space:]]*,[[:space:]]*[a-z0-9_-]+)*[[:space:]]*$' \
   && ! printf '%s' "$FJR" | grep -qiE '^(true|false|0|1|yes|no)$'; then
  if printf ',%s,' "$FJR" | tr -d ' ' | grep -q ",$FN,"; then die "FUNCTIONS_JWT_REQUIRED names $FN — it must not require a JWT. Nothing written."; fi
  JWT_ACT="a"; log "JWT (a): main/index.ts reads FUNCTIONS_JWT_REQUIRED = '$FJR' (functions that require a JWT); $FN is not on it → no change"
elif grep -q "VERIFY_JWT" "$MAIN" && [ "$VJ" = "false" ] && ! grep -q "FUNCTIONS_JWT_REQUIRED" "$MAIN"; then
  JWT_ACT="b"; log "JWT (b): main/index.ts reads VERIFY_JWT and the container has VERIFY_JWT=false → no change"
elif [ "$(grep -c "'website-request-ingest'\|\"website-request-ingest\"" "$MAIN" || true)" = 1 ]; then
  JWT_ACT="c"; log "JWT (c): main/index.ts has a list naming website-request-ingest → $FN will be added next to it"
else
  log "VERIFY_JWT='$VJ' · FUNCTIONS_JWT_REQUIRED='$FJR' · main/index.ts JWT lines:"; jwt_lines
  die "JWT (d): cannot tell how main/index.ts lets $FN through without a JWT. Nothing written. Send these lines to the reception chat."
fi

# ---------- 1) backup + the function ----------
mkdir -p "$BACKUPS"; chmod 700 "$BACKUPS"
BK=$BACKUPS/$FN-$(date +%Y%m%d-%H%M%S); mkdir -p "$BK"; chmod 700 "$BK"; log "backup dir: $BK"
[ -d "$DIR/$FN" ] && cp -a "$DIR/$FN" "$BK/$FN.old"
mkdir -p "$DIR/$FN"; install -m 0644 "$TMP/index.ts" "$DIR/$FN/index.ts"
[ "$(md5sum "$DIR/$FN/index.ts" | cut -d' ' -f1)" = "$WANT" ] || die "written md5 mismatch — roll back with: --rollback $BK"
log "wrote $DIR/$FN/index.ts"

# ---------- 2) JWT (only case c writes) ----------
if [ "$JWT_ACT" = c ] && ! grep -q "$FN" "$MAIN"; then
  cp -a "$MAIN" "$BK/main.index.ts"
  sed -i "s/\(['\"]\)website-request-ingest\1/&, \1$FN\1/" "$MAIN"
  grep -q "$FN" "$MAIN" || die "could not add $FN to main/index.ts — roll back with: --rollback $BK"
  log "main/index.ts: added '$FN' next to website-request-ingest"
fi

# ---------- 3) the secret in its own env file + env_file in the override ----------
if [ -s "$ENVF" ] && grep -qE '^VEZEETA_SMS_SECRET=.{32,}$' "$ENVF"; then log "keeping the existing $ENVF"
else (umask 077; printf 'VEZEETA_SMS_SECRET=%s\n' "$(openssl rand -hex 24)" > "$ENVF"); log "generated $ENVF"; fi
chmod 600 "$ENVF"; SECRET=$(sed -n 's/^VEZEETA_SMS_SECRET=//p' "$ENVF" | head -1)
[ "${#SECRET}" -ge 32 ] || die "secret too short in $ENVF — roll back with: --rollback $BK"
log "VEZEETA_SMS_SECRET (${SECRET:0:4}…) in $ENVF (0600)"
cp -a "$OV" "$BK/override.bak"; echo "$OV" > "$BK/override.path"
python3 - "$OV" vezeeta-sms.env <<'PY' || die "could not add env_file to $OV — roll back with: --rollback $BK"
import re,sys
path,name=sys.argv[1],sys.argv[2]
L=open(path).read().split('\n')
i=next(k for k,l in enumerate(L) if re.match(r'^(\s+)functions:\s*(#.*)?$',l))
ind=len(L[i])-len(L[i].lstrip()); end=len(L)
for k in range(i+1,len(L)):
    s=L[k]
    if s.strip() and not s.lstrip().startswith('#') and len(s)-len(s.lstrip())<=ind: end=k; break
blk=range(i+1,end)
e=next((k for k in blk if re.match(r'^\s+env_file:',L[k])),None)
if e is None:
    sub=next((len(L[k])-len(L[k].lstrip()) for k in blk if L[k].strip()),ind+2)
    L[i+1:i+1]=[' '*sub+'env_file:',' '*(sub+2)+'- '+name]
else:
    m=re.match(r'^(\s+)env_file:\s*(.*?)\s*(#.*)?$',L[e]); eind=len(m.group(1)); val=m.group(2)
    if val and not val.startswith('['):
        if val.strip('"\'')==name: sys.exit(0)
        L[e:e+1]=[' '*eind+'env_file:',' '*(eind+2)+'- '+val,' '*(eind+2)+'- '+name]
    elif val.startswith('['):
        items=[x.strip() for x in val.strip('[]').split(',') if x.strip()]
        if name in [x.strip('"\'') for x in items]: sys.exit(0)
        L[e]=' '*eind+'env_file: ['+', '.join(items+[name])+']'
    else:
        last=e; li=None
        for k in range(e+1,end):
            if re.match(r'^\s+-\s',L[k]): last=k; li=len(L[k])-len(L[k].lstrip()); 
            elif L[k].strip(): break
        if any(L[k].strip().lstrip('- ').strip('"\'')==name for k in range(e+1,last+1)): sys.exit(0)
        L.insert(last+1,' '*(li if li is not None else eind+2)+'- '+name)
open(path,'w').write('\n'.join(L))
PY
grep -q "vezeeta-sms.env" "$OV" || die "env_file not added — roll back with: --rollback $BK"
log "override: vezeeta-sms.env is in the functions service's env_file"
compose config >/dev/null 2>&1 || die "docker compose config is invalid after the change — roll back with: --rollback $BK"

# ---------- 4) reload + checks ----------
recreate
GOTENV=$(docker exec "$C" printenv VEZEETA_SMS_SECRET 2>/dev/null || true)
[ "$GOTENV" = "$SECRET" ] || die "the container does not see VEZEETA_SMS_SECRET — roll back with: --rollback $BK"
log "container has VEZEETA_SMS_SECRET (${GOTENV:0:4}…) ✓"
URL="$API/functions/v1/$FN"; CODE=000; BODY=""
for i in $(seq 1 20); do
  BODY=$(curl -s -w '\n%{http_code}' -A swnw-deploy-check -X POST "$URL" -H 'Content-Type: application/json' -d '{"from":"TEST-DEPLOY","text":"TEST"}' || true)
  CODE=${BODY##*$'\n'}; BODY=${BODY%$'\n'*}; [ "$CODE" = 401 ] && break; sleep 2
done
[ "$CODE" = 401 ] || die "POST without the header answered $CODE (want 401) — roll back with: --rollback $BK"
case "$BODY" in *UNAUTHORIZED*) log "POST without the header → 401 from the function itself ($BODY) ✓";;
  *) die "401 came from the gateway, not the function ($BODY): JWT is still required — roll back with: --rollback $BK";; esac
OUT=$(curl -s -A swnw-deploy-check -X POST "$URL" -H 'Content-Type: application/json' -H "X-Vezeeta-Sms-Secret: $SECRET" \
      -d "{\"from\":\"TEST-DEPLOY\",\"text\":\"TEST\",\"sentStamp\":$(date +%s%3N)}" || true)
case "$OUT" in *'"ok":true'*) log "POST with the header → $OUT ✓";; *) die "POST with the header answered: $OUT — roll back with: --rollback $BK";; esac
DB=$(find_db || true)
if [ -n "$DB" ]; then
  DEL=$(docker exec "$DB" psql -U postgres -tAc "delete from public.vezeeta_sms where sender = 'TEST-DEPLOY' and body = 'TEST' returning id" 2>/dev/null | grep -c . || true)
  log "deleted the test row(s) from public.vezeeta_sms: $DEL"
else log "WARN: db container not found — delete by hand: delete from public.vezeeta_sms where sender='TEST-DEPLOY' and body='TEST';"; fi
log "DONE. The key is in $ENVF (0600) — hand it to the owner privately, never in a chat. Phone steps: docs/VEZEETA-SMS.md. Backup: $BK"
