#!/usr/bin/env bash
# Deploy edge function «vezeeta-sms-ingest» (PR #1184, «رسايل فيزيتا») to the self-hosted Supabase. Run on the server as root,
# AFTER migration 20261206100000_vezeeta_sms_inbox is applied (the function calls public.vezeeta_sms_ingest).
# Runs as the server user «swnw» (the bridge user, has docker) — NO sudo:
#   FUNCTIONS_DIR=/home/swnw/selfhost/supabase/volumes/functions CONTAINER=supabase-edge-functions bash vezeeta-sms-ingest-edge.sh
#   … bash vezeeta-sms-ingest-edge.sh --rollback DIR   # undo (DIR = the backup folder the deploy printed)
# Env (optional): FUNCTIONS_DIR (default /home/swnw/selfhost/supabase/volumes/functions), STACK_DIR (default
#                 /home/swnw/selfhost/supabase), CONTAINER (auto: edge runtime), DB_CONTAINER (auto: supabase-db),
#                 SWNW_HOME (default /home/swnw), API (https://api.swnwclinics.com)
# Steps:
#  1) the embedded index.ts must be md5 fc978ec1a98f4e559bbc53e9b53788bc; backup; write volumes/functions/vezeeta-sms-ingest/index.ts.
#  2) verify_jwt=false: self-hosted edge-runtime has NO per-function config.toml; its volumes/functions/main/index.ts decides.
#     - main reads VERIFY_JWT from env and the container has VERIFY_JWT=false → nothing to change (every function checks its own auth);
#     - main has a per-function exception list that already names website-request-ingest (the same machine-to-machine kind)
#       → «vezeeta-sms-ingest» is added next to it in that list only (backup of main/index.ts first);
#     - anything else → STOP and print what was found (nothing is changed globally).
#  3) VEZEETA_SMS_SECRET = openssl rand -hex 24, kept in /home/swnw/.swnw-secrets/VEZEETA_SMS_SECRET (dir 0700, file 0600), and
#     added to the SAME env file under /home/swnw/selfhost/supabase that already holds WEBSITE_REQUEST_SECRET (grep there only, no
#     volumes / examples; STOP if not exactly one). Backups: /home/swnw/swnw-deploy-backups/ (0700).
#     If a value already exists it is kept (re-run safe). The log shows only its first 4 characters.
#  4) the edge-functions service is recreated so it loads the new env (docker compose up -d --no-deps <service>; plain
#     «docker restart» does not re-read env), then: POST without the header → 401; POST with the header and text «TEST» from
#     sender «TEST-DEPLOY» → 200 {created:true}; that test row is then DELETED from public.vezeeta_sms (not marked done), so
#     reception never sees it.
#  5) --rollback DIR: removes the function folder (or restores the old one), restores main/index.ts and the env file from DIR,
#     recreates the service. The stored secret file is kept (delete /home/swnw/.swnw-secrets/VEZEETA_SMS_SECRET by hand if wanted).
set -euo pipefail
WANT=fc978ec1a98f4e559bbc53e9b53788bc
FN=vezeeta-sms-ingest
API=${API:-https://api.swnwclinics.com}
SWNW_HOME=${SWNW_HOME:-/home/swnw}
SECRETS_DIR=$SWNW_HOME/.swnw-secrets
SECRET_FILE=$SECRETS_DIR/VEZEETA_SMS_SECRET
BACKUPS=$SWNW_HOME/swnw-deploy-backups
log(){ printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die(){ log "STOP: $*"; exit 1; }
command -v docker >/dev/null || die "docker not found for $(id -un)"
docker ps >/dev/null 2>&1 || die "$(id -un) cannot use docker"

find_dir(){
  if [ -n "${FUNCTIONS_DIR:-}" ]; then echo "$FUNCTIONS_DIR"; return; fi
  for d in /home/swnw/selfhost/supabase/volumes/functions /opt/supabase/docker/volumes/functions /srv/supabase/docker/volumes/functions \
           /home/*/supabase/docker/volumes/functions /opt/*/docker/volumes/functions /opt/*/volumes/functions; do
    [ -d "$d/website-request-ingest" ] && { echo "$d"; return; }
  done
  local hit; hit=$(find / -xdev -type d -path "*/volumes/functions/website-request-ingest" 2>/dev/null | head -1 || true)
  [ -n "$hit" ] && dirname "$hit"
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
  local svc; svc=$(compose_service "$C")
  if [ -n "$svc" ]; then compose up -d --no-deps --force-recreate "$svc" >/dev/null; log "recreated service $svc (env reloaded)"
  else docker restart "$C" >/dev/null; log "WARN: no compose label on $C — restarted only (env may not reload)"; fi
  local i; for i in $(seq 1 40); do C2=$(find_container || true); [ -n "$C2" ] && docker exec "$C2" true 2>/dev/null && { C=$C2; return 0; }; sleep 1; done
  die "edge-functions container did not come back"
}

DIR=$(find_dir); [ -n "$DIR" ] || die "functions dir not found (set FUNCTIONS_DIR=/path/to/volumes/functions)"
STACK=${STACK_DIR:-/home/swnw/selfhost/supabase}
[ -d "$STACK" ] || STACK=$(cd "$DIR/../.." && pwd)
[ -f "$STACK/docker-compose.yml" ] || [ -f "$STACK/docker-compose.yaml" ] || die "no docker-compose.yml in $STACK (set STACK_DIR)"
C=$(find_container || true); [ -n "$C" ] || die "edge-runtime container not found (set CONTAINER=name)"
MAIN="$DIR/main/index.ts"

if [ "${1:-}" = "--rollback" ]; then
  BK=${2:?backup dir}; [ -d "$BK" ] || die "no backup dir $BK"
  if [ -d "$BK/$FN.old" ]; then rm -rf "$DIR/$FN"; cp -a "$BK/$FN.old" "$DIR/$FN"; log "restored the previous $FN"; else rm -rf "$DIR/$FN"; log "removed $DIR/$FN"; fi
  [ -f "$BK/main.index.ts" ] && { cp -a "$BK/main.index.ts" "$MAIN"; log "restored main/index.ts"; }
  if [ -f "$BK/envfile.path" ]; then EF=$(cat "$BK/envfile.path"); cp -a "$BK/envfile.bak" "$EF"; log "restored $EF"; fi
  if [ -f "$BK/compose.path" ]; then CF=$(cat "$BK/compose.path"); cp -a "$BK/compose.bak" "$CF"; log "restored $CF"; fi
  recreate; log "rollback done"; exit 0
fi

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
base64 -d > "$TMP/index.ts" <<'B64'
aW1wb3J0ICJqc3I6QHN1cGFiYXNlL2Z1bmN0aW9ucy1qcy9lZGdlLXJ1bnRpbWUuZC50cyI7CmltcG9ydCB7IGNyZWF0ZUNsaWVudCB9IGZyb20gIm5wbTpAc3VwYWJhc2Uvc3VwYWJhc2UtanNAMiI7CgovLyDCq9ix2LPYp9mK2YQg2YHZitiy2YrYqtinwrsgKG93bmVyIDIwMjYtMTItMDYpLiBUaGUgY2VudGVyJ3MgQW5kcm9pZCBwaG9uZSBydW5zIMKrU01TIHRvIFVSTCBGb3J3YXJkZXLCuyAoZG9jcy9WRVpFRVRBLVNNUy5tZCk6IGV2ZXJ5IFNNUyBmcm9tCi8vIFZlemVldGEgaXMgcG9zdGVkIGhlcmUgd2l0aCB0aGUgaGVhZGVyIFgtVmV6ZWV0YS1TbXMtU2VjcmV0IChFZGdlIHNlY3JldCBWRVpFRVRBX1NNU19TRUNSRVQpLiBNYWNoaW5lLXRvLW1hY2hpbmUsIG5vIHVzZXIgSldULgovLyBCb2R5ICh0aGUgYXBwJ3MgSlNPTiB0ZW1wbGF0ZSk6IHsiZnJvbSI6IiVmcm9tJSIsInRleHQiOiIldGV4dCUiLCJzZW50U3RhbXAiOiVzZW50U3RhbXAlLCJyZWNlaXZlZFN0YW1wIjolcmVjZWl2ZWRTdGFtcCUsInNpbSI6IiVzaW0lIn0uCi8vIE9wdGlvbmFsIEVkZ2Ugc2VjcmV0IFZFWkVFVEFfU01TX1NFTkRFUlMgPSBjb21tYSBsaXN0IG9mIGFsbG93ZWQgc2VuZGVyIG5hbWVzIChjYXNlLWluc2Vuc2l0aXZlKS4gQW55IG90aGVyIHNlbmRlciBpcyBhbnN3ZXJlZAovLyBvayBhbmQgc3RvcmVkIG5vd2hlcmUgKHRoZSBwaG9uZSBmaWx0ZXIgaXMgdGhlIGZpcnN0IGdhdGU7IHRoaXMgaXMgdGhlIHNlY29uZCkuCi8vIFN0b3JlcyB0aGUgU01TIGFzIGl0IGNhbWUgKHB1YmxpYy52ZXplZXRhX3Ntc19pbmdlc3QsIGlkZW1wb3RlbnQgb24gYSBzaGEtMjU2IG9mIHNlbmRlciB8IHRleHQgfCBzZW50IHRpbWUpLiBOZXZlciBsb2dzIHRoZSB0ZXh0LgoKY29uc3QgU0VDUkVUID0gRGVuby5lbnYuZ2V0KCJWRVpFRVRBX1NNU19TRUNSRVQiKTsKY29uc3QgU0VOREVSUyA9IChEZW5vLmVudi5nZXQoIlZFWkVFVEFfU01TX1NFTkRFUlMiKSB8fCAiIikuc3BsaXQoIiwiKS5tYXAoKHMpID0+IHMudHJpbSgpLnRvTG93ZXJDYXNlKCkpLmZpbHRlcihCb29sZWFuKTsKY29uc3QgTUFYX0JPRFkgPSA4MDAwOwoKZnVuY3Rpb24gc2VydmljZUtleSgpOiBzdHJpbmcgfCBudWxsIHsKICBjb25zdCByYXcgPSBEZW5vLmVudi5nZXQoIlNVUEFCQVNFX1NFQ1JFVF9LRVlTIik7CiAgaWYgKHJhdykgeyB0cnkgeyBjb25zdCBwID0gSlNPTi5wYXJzZShyYXcpOyBpZiAodHlwZW9mIHA/LmRlZmF1bHQgPT09ICJzdHJpbmciICYmIHAuZGVmYXVsdCkgcmV0dXJuIHAuZGVmYXVsdDsgfSBjYXRjaCB7IC8qIGxlZ2FjeSAqLyB9IH0KICByZXR1cm4gRGVuby5lbnYuZ2V0KCJTVVBBQkFTRV9TRVJWSUNFX1JPTEVfS0VZIikgfHwgbnVsbDsKfQpjb25zdCBqc29uID0gKGI6IHVua25vd24sIHMgPSAyMDApID0+IG5ldyBSZXNwb25zZShKU09OLnN0cmluZ2lmeShiKSwgeyBzdGF0dXM6IHMsIGhlYWRlcnM6IHsgIkNvbnRlbnQtVHlwZSI6ICJhcHBsaWNhdGlvbi9qc29uIiB9IH0pOwpmdW5jdGlvbiBzYWZlRXF1YWwoYTogc3RyaW5nLCBiOiBzdHJpbmcpIHsKICBpZiAoYS5sZW5ndGggIT09IGIubGVuZ3RoKSByZXR1cm4gZmFsc2U7CiAgbGV0IGQgPSAwOyBmb3IgKGxldCBpID0gMDsgaSA8IGEubGVuZ3RoOyBpKyspIGQgfD0gYS5jaGFyQ29kZUF0KGkpIF4gYi5jaGFyQ29kZUF0KGkpOwogIHJldHVybiBkID09PSAwOwp9CmFzeW5jIGZ1bmN0aW9uIHNoYTI1Nih0ZXh0OiBzdHJpbmcpIHsKICBjb25zdCBidWYgPSBhd2FpdCBjcnlwdG8uc3VidGxlLmRpZ2VzdCgiU0hBLTI1NiIsIG5ldyBUZXh0RW5jb2RlcigpLmVuY29kZSgic3dudy12ZXplZXRhLXNtczoiICsgdGV4dCkpOwogIHJldHVybiBBcnJheS5mcm9tKG5ldyBVaW50OEFycmF5KGJ1ZikpLm1hcCgoeCkgPT4geC50b1N0cmluZygxNikucGFkU3RhcnQoMiwgIjAiKSkuam9pbigiIik7Cn0KZnVuY3Rpb24gc3RhbXAodjogdW5rbm93bik6IHN0cmluZyB8IG51bGwgewogIGNvbnN0IG4gPSB0eXBlb2YgdiA9PT0gIm51bWJlciIgPyB2IDogdHlwZW9mIHYgPT09ICJzdHJpbmciICYmIC9eXGR7MTAsMTN9JC8udGVzdCh2KSA/IE51bWJlcih2KSA6IE5hTjsKICBpZiAoIU51bWJlci5pc0Zpbml0ZShuKSkgcmV0dXJuIG51bGw7CiAgY29uc3QgZCA9IG5ldyBEYXRlKG4gPCAxZTEyID8gbiAqIDEwMDAgOiBuKTsKICByZXR1cm4gaXNOYU4oZC5nZXRUaW1lKCkpID8gbnVsbCA6IGQudG9JU09TdHJpbmcoKTsKfQoKRGVuby5zZXJ2ZShhc3luYyAocmVxKSA9PiB7CiAgaWYgKHJlcS5tZXRob2QgIT09ICJQT1NUIikgcmV0dXJuIGpzb24oeyBvazogZmFsc2UsIGVycm9yOiAiUE9TVCBvbmx5IiB9LCA0MDUpOwogIGlmICghU0VDUkVUKSByZXR1cm4ganNvbih7IG9rOiBmYWxzZSwgZXJyb3I6ICJNSVNDT05GSUdVUkVEIiB9LCA1MDApOwogIGlmICghc2FmZUVxdWFsKHJlcS5oZWFkZXJzLmdldCgiWC1WZXplZXRhLVNtcy1TZWNyZXQiKSB8fCAiIiwgU0VDUkVUKSkgcmV0dXJuIGpzb24oeyBvazogZmFsc2UsIGVycm9yOiAiVU5BVVRIT1JJWkVEIiB9LCA0MDEpOwogIGNvbnN0IHJhdyA9IGF3YWl0IHJlcS50ZXh0KCk7CiAgaWYgKHJhdy5sZW5ndGggPiBNQVhfQk9EWSkgcmV0dXJuIGpzb24oeyBvazogZmFsc2UsIGVycm9yOiAidG9vX2xhcmdlIiB9LCA0MTMpOwogIGxldCBiOiBSZWNvcmQ8c3RyaW5nLCB1bmtub3duPiB8IG51bGwgPSBudWxsOwogIHRyeSB7IGIgPSBKU09OLnBhcnNlKHJhdyk7IH0gY2F0Y2ggeyBiID0gbnVsbDsgfQogIGlmICghYiB8fCB0eXBlb2YgYiAhPT0gIm9iamVjdCIgfHwgQXJyYXkuaXNBcnJheShiKSkgcmV0dXJuIGpzb24oeyBvazogZmFsc2UsIGVycm9yOiAiaW52YWxpZF9qc29uIiB9LCA0MDApOwogIGNvbnN0IGZyb20gPSBTdHJpbmcoYi5mcm9tID8/ICIiKS50cmltKCkuc2xpY2UoMCwgNjApLCB0ZXh0ID0gU3RyaW5nKGIudGV4dCA/PyAiIikudHJpbSgpOwogIGlmICghZnJvbSB8fCAhdGV4dCkgcmV0dXJuIGpzb24oeyBvazogZmFsc2UsIGVycm9yOiAiaW52YWxpZCIgfSwgNDAwKTsKICBpZiAoU0VOREVSUy5sZW5ndGggJiYgIVNFTkRFUlMuaW5jbHVkZXMoZnJvbS50b0xvd2VyQ2FzZSgpKSkgcmV0dXJuIGpzb24oeyBvazogdHJ1ZSwgc2tpcHBlZDogdHJ1ZSB9KTsKICBjb25zdCBzZW50ID0gc3RhbXAoYi5zZW50U3RhbXApIHx8IHN0YW1wKGIucmVjZWl2ZWRTdGFtcCk7CiAgY29uc3QgYXJncyA9IHsgcF9rZXk6IGF3YWl0IHNoYTI1Nihmcm9tICsgInwiICsgdGV4dCArICJ8IiArIChzZW50IHx8ICIiKSksIHBfc2VuZGVyOiBmcm9tLCBwX2JvZHk6IHRleHQuc2xpY2UoMCwgMjAwMCksIHBfc2VudF9hdDogc2VudCB9OwogIGNvbnN0IGtleSA9IHNlcnZpY2VLZXkoKTsgaWYgKCFrZXkpIHJldHVybiBqc29uKHsgb2s6IGZhbHNlLCBlcnJvcjogIk1JU0NPTkZJR1VSRUQiIH0sIDUwMCk7CiAgY29uc3QgZGIgPSBjcmVhdGVDbGllbnQoRGVuby5lbnYuZ2V0KCJTVVBBQkFTRV9VUkwiKSEsIGtleSwgeyBhdXRoOiB7IHBlcnNpc3RTZXNzaW9uOiBmYWxzZSB9IH0pOwogIGNvbnN0IHsgZGF0YSwgZXJyb3IgfSA9IGF3YWl0IGRiLnJwYygidmV6ZWV0YV9zbXNfaW5nZXN0IiwgYXJncyk7CiAgaWYgKGVycm9yKSByZXR1cm4ganNvbih7IG9rOiBmYWxzZSwgZXJyb3I6ICJpbmdlc3RfZmFpbGVkIiB9LCA1MDApOwogIGlmICghZGF0YT8ub2spIHJldHVybiBqc29uKHsgb2s6IGZhbHNlLCBlcnJvcjogZGF0YT8uZXJyb3IgfHwgImludmFsaWQiIH0sIGRhdGE/LmVycm9yID09PSAicmF0ZV9saW1pdGVkIiA/IDQyOSA6IDQwMCk7CiAgcmV0dXJuIGpzb24oeyBvazogdHJ1ZSwgY3JlYXRlZDogISFkYXRhLmNyZWF0ZWQgfSk7Cn0pOwo=
B64
GOT=$(md5sum "$TMP/index.ts" | cut -d' ' -f1); [ "$GOT" = "$WANT" ] || die "embedded file md5 $GOT ≠ $WANT"
log "embedded index.ts md5 OK ($GOT) · functions dir $DIR · stack $STACK · container $C"
mkdir -p "$BACKUPS"; chmod 700 "$BACKUPS"
BK=$BACKUPS/$FN-$(date +%Y%m%d-%H%M%S); mkdir -p "$BK"; chmod 700 "$BK"
log "backup dir: $BK"

# pre-flight: exactly one env file under the stack holds WEBSITE_REQUEST_SECRET (checked before anything is written)
mapfile -t HITS < <(grep -rlE '^[[:space:]]*(export[[:space:]]+)?WEBSITE_REQUEST_SECRET=' "$STACK" --exclude-dir=volumes --exclude-dir=.git --include='*.env' --include='.env*' --include='*env*' --exclude='*example*' --exclude='*.bak*' --exclude='*.sample' 2>/dev/null || true)
[ "${#HITS[@]}" = 1 ] || die "WEBSITE_REQUEST_SECRET is defined in ${#HITS[@]} env files (${HITS[*]:-none}) — set VEZEETA_SMS_SECRET there by hand from $SECRET_FILE"
# 1) the function
[ -d "$DIR/$FN" ] && cp -a "$DIR/$FN" "$BK/$FN.old"
mkdir -p "$DIR/$FN"; install -m 0644 "$TMP/index.ts" "$DIR/$FN/index.ts"
[ "$(md5sum "$DIR/$FN/index.ts" | cut -d' ' -f1)" = "$WANT" ] || die "written md5 mismatch — roll back with: --rollback $BK"
log "wrote $DIR/$FN/index.ts"

# 2) verify_jwt=false on the self-hosted runtime
[ -f "$MAIN" ] || die "$MAIN not found"
VJ=$(docker exec "$C" printenv VERIFY_JWT 2>/dev/null || true)
if grep -q "website-request-ingest" "$MAIN"; then
  if grep -q "$FN" "$MAIN"; then log "main/index.ts already lists $FN"; else
    cp -a "$MAIN" "$BK/main.index.ts"
    N=$(grep -c "'website-request-ingest'\|\"website-request-ingest\"" "$MAIN" || true)
    [ "$N" = 1 ] || die "main/index.ts names website-request-ingest $N times — add '$FN' next to it by hand (backup in $BK)"
    sed -i "s/\(['\"]\)website-request-ingest\1/&, \1$FN\1/" "$MAIN"
    grep -q "$FN" "$MAIN" || die "could not add $FN to main/index.ts"
    log "main/index.ts: added '$FN' to the same no-JWT list as website-request-ingest"
  fi
elif grep -q "VERIFY_JWT" "$MAIN" && [ "$VJ" = "false" ]; then
  log "main/index.ts reads VERIFY_JWT and the container has VERIFY_JWT=false → no JWT at the gateway; the function checks its own secret"
else
  die "cannot tell how main/index.ts skips JWT (VERIFY_JWT='$VJ', website-request-ingest not named). Nothing changed globally. Look at $MAIN; roll back with --rollback $BK"
fi

# 3) the secret, in the env file that already holds WEBSITE_REQUEST_SECRET
mkdir -p "$SECRETS_DIR"; chmod 700 "$SECRETS_DIR"
if [ ! -s "$SECRET_FILE" ]; then (umask 077; openssl rand -hex 24 > "$SECRET_FILE"); log "generated a new VEZEETA_SMS_SECRET"; else log "keeping the existing VEZEETA_SMS_SECRET"; fi
chmod 600 "$SECRET_FILE"; SECRET=$(tr -d '\n' < "$SECRET_FILE")
[ "${#SECRET}" -ge 32 ] || die "secret too short in $SECRET_FILE"
EF=${HITS[0]}; cp -a "$EF" "$BK/envfile.bak"; echo "$EF" > "$BK/envfile.path"
if grep -qE '^[[:space:]]*(export[[:space:]]+)?VEZEETA_SMS_SECRET=' "$EF"; then
  sed -i -E "s|^([[:space:]]*(export[[:space:]]+)?VEZEETA_SMS_SECRET=).*|\1$SECRET|" "$EF"
else printf '\nVEZEETA_SMS_SECRET=%s\n' "$SECRET" >> "$EF"; fi
log "VEZEETA_SMS_SECRET (${SECRET:0:4}…) written to $EF"
if grep -q "WEBSITE_REQUEST_SECRET" "$STACK"/docker-compose.y*ml && ! grep -q "VEZEETA_SMS_SECRET" "$STACK"/docker-compose.y*ml; then
  CF=$(ls "$STACK"/docker-compose.y*ml | head -1); cp -a "$CF" "$BK/compose.bak"
  L=$(grep -n "WEBSITE_REQUEST_SECRET" "$CF" | head -1); LN=${L%%:*}; LINE=${L#*:}
  NEW=$(printf '%s' "$LINE" | sed 's/WEBSITE_REQUEST_SECRET/VEZEETA_SMS_SECRET/g')
  awk -v n="$LN" -v t="$NEW" '{print} NR==n{print t}' "$CF" > "$CF.new" && cat "$CF.new" > "$CF" && rm -f "$CF.new"; log "docker-compose: VEZEETA_SMS_SECRET passed the same way as WEBSITE_REQUEST_SECRET (line $LN)"
  echo "$CF" > "$BK/compose.path"
fi

# 4) reload + checks
recreate
GOTENV=$(docker exec "$C" printenv VEZEETA_SMS_SECRET 2>/dev/null || true)
[ "$GOTENV" = "$SECRET" ] || die "the container does not see VEZEETA_SMS_SECRET — roll back with: --rollback $BK"
log "container has VEZEETA_SMS_SECRET (${GOTENV:0:4}…) ✓"
URL="$API/functions/v1/$FN"; CODE=000
for i in $(seq 1 20); do CODE=$(curl -s -o /dev/null -w '%{http_code}' -A swnw-deploy-check -X POST "$URL" -H 'Content-Type: application/json' -d '{"from":"TEST-DEPLOY","text":"TEST"}' || true); [ "$CODE" = 401 ] && break; sleep 2; done
[ "$CODE" = 401 ] || die "POST without the header answered $CODE (want 401) — roll back with: --rollback $BK"
log "POST without the header → 401 ✓"
OUT=$(curl -s -A swnw-deploy-check -X POST "$URL" -H 'Content-Type: application/json' -H "X-Vezeeta-Sms-Secret: $SECRET" \
      -d "{\"from\":\"TEST-DEPLOY\",\"text\":\"TEST\",\"sentStamp\":$(date +%s%3N)}" || true)
case "$OUT" in *'"ok":true'*) log "POST with the header → $OUT ✓";; *) die "POST with the header answered: $OUT — roll back with: --rollback $BK";; esac
DB=$(find_db || true)
if [ -n "$DB" ]; then
  DEL=$(docker exec "$DB" psql -U postgres -tAc "delete from public.vezeeta_sms where sender = 'TEST-DEPLOY' and body = 'TEST' returning id" 2>/dev/null | grep -c . || true)
  log "deleted the test row(s) from public.vezeeta_sms: $DEL"
else log "WARN: db container not found — delete the TEST-DEPLOY row by hand: delete from public.vezeeta_sms where sender='TEST-DEPLOY' and body='TEST';"; fi
log "DONE. Give the owner the key privately (it is in $SECRET_FILE — never paste it in a chat). Phone steps: docs/VEZEETA-SMS.md. Backup: $BK"
