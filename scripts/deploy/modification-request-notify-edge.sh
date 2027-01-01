#!/usr/bin/env bash
# Deploy edge function «modification-request-notify» («طلب تعديل» → e-mail to Muse; PR #1471, mig 20261215400000) to the self-hosted
# Supabase, AFTER migration 20261215400000 is applied. Writes NO secret: the owner creates the env file himself (step 2).
# Runs as the server user «swnw» (has docker) — NO sudo:
#   bash modification-request-notify-edge.sh --inspect        # read-only: mail setting NAMES the container has, env_file lines; changes nothing
#   bash modification-request-notify-edge.sh                  # deploy
#   bash modification-request-notify-edge.sh --rollback DIR   # undo (DIR = the backup folder the deploy printed)
# Env (optional): FUNCTIONS_DIR, STACK_DIR (default /home/swnw/selfhost/supabase), CONTAINER (auto), SWNW_HOME (default /home/swnw),
#                 API (https://api.swnwclinics.com)
# Mail settings (read by the function from the container environment; NAMES only here, values never printed):
#   RESEND_API_KEY          the existing Resend key — if the container already has it (e.g. through meetings-mail.env), nothing new
#   MODIFICATION_MAIL_FROM  the sender, e.g. «Swnw Dashboard <noreply@DOMAIN>» on a domain verified in that Resend account
#                           (falls back to CONTRACTING_EMAIL_FROM). Not a secret.
#   MODIFICATION_MAIL_TO    optional, default swnw-reviewer@muse.ai · MODIFICATION_MAIL_PROVIDER optional (resend | gmail)
#   The owner puts the missing ones in $STACK/modification-mail.env (one NAME=value per line); this script only adds that file to the
#   functions service's env_file, sets it to 0600 and checks the NAMES inside the container.
# Steps:
#  pre-flight (nothing written before all pass): the 3 embedded files' md5; python3; $STACK/docker-compose.override.yml has a
#     «functions» service; service-report-notify/core.mjs on the server is either missing or identical (the shared mail helper this
#     function imports — never overwritten when different).
#  1) backup to /home/swnw/swnw-deploy-backups/modification-request-notify-<ts>-<rand>/ (0700, one per run); write volumes/functions/
#     modification-request-notify/{index.ts,core.mjs} (+ service-report-notify/core.mjs only if it was missing).
#  2) if $STACK/modification-mail.env exists: chmod 600 and add it to env_file (backup first); if not: WARN and skip (requests still
#     save; the mail shows «EMAIL_NOT_CONFIGURED» until the file is made and this script is run again).
#  3) the functions service is recreated; checks: the mail setting NAMES in the container; POST without a token → 401; POST with the
#     anon key only → 403 NOT_ALLOWED_OR_NOT_FOUND from the function itself (proves it runs). No e-mail is sent by this script: the
#     first real request does that, and its status shows on the managers' screen.
#  4) --rollback DIR: the function folder (and the helper, if this script wrote it) and the override go back; the service is recreated.
#     modification-mail.env is kept.
set -euo pipefail
FN=modification-request-notify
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
compose_service(){ docker inspect -f '{{ index .Config.Labels "com.docker.compose.service" }}' "$1" 2>/dev/null || true; }
compose(){ (cd "$STACK" && if docker compose version >/dev/null 2>&1; then docker compose "$@"; else docker-compose "$@"; fi); }
recreate(){
  local svc; svc=$(compose_service "$C"); svc=${svc:-functions}
  compose up -d --no-deps --force-recreate "$svc" >/dev/null; log "recreated service $svc (env reloaded)"
  local i; for i in $(seq 1 40); do C2=$(find_container || true); [ -n "$C2" ] && docker exec "$C2" true 2>/dev/null && { C=$C2; return 0; }; sleep 1; done
  die "edge-functions container did not come back"
}
# which of the mail setting NAMES the container has (never the values)
mail_names(){ docker exec "$C" sh -c 'printenv | cut -d= -f1' 2>/dev/null | grep -E '^(RESEND_API_KEY|MODIFICATION_MAIL_FROM|MODIFICATION_MAIL_TO|MODIFICATION_MAIL_PROVIDER|CONTRACTING_EMAIL_FROM|GMAIL_FROM|GMAIL_CLIENT_ID|BREVO_API_KEY|SENDGRID_API_KEY)$' | sort | tr '\n' ' ' || true; }
# not grep -q: it stops at the first match, the writer can then fail on the closed pipe, and pipefail reports a present key as missing
has_name(){ docker exec "$C" sh -c 'printenv | cut -d= -f1' 2>/dev/null | grep -x "$1" >/dev/null; }

DIR=$(find_dir); [ -n "$DIR" ] || die "functions dir not found (set FUNCTIONS_DIR=/path/to/volumes/functions)"
STACK=${STACK_DIR:-/home/swnw/selfhost/supabase}
[ -f "$STACK/docker-compose.yml" ] || [ -f "$STACK/docker-compose.yaml" ] || die "no docker-compose.yml in $STACK (set STACK_DIR)"
OV=$STACK/docker-compose.override.yml; [ -f "$OV" ] || OV=$STACK/docker-compose.override.yaml
ENVF=$STACK/modification-mail.env
C=$(find_container || true); [ -n "$C" ] || die "edge-runtime container not found (set CONTAINER=name)"

if [ "${1:-}" = "--inspect" ]; then
  log "functions dir $DIR · stack $STACK · container $C · override $OV"
  log "mail setting NAMES in the container: $(mail_names)"
  if [ -f "$ENVF" ]; then log "$ENVF exists ($(stat -c %a "$ENVF")); NAMES inside: $(cut -d= -f1 "$ENVF" | grep -E '^[A-Z_]+$' | tr '\n' ' ')"; else log "$ENVF does not exist yet"; fi
  log "env files the functions service loads:"; grep -n -E 'env_file|^[[:space:]]*-[[:space:]]*[^[:space:]]+\.env' "$OV" 2>/dev/null || echo "(no override)"
  if [ -f "$DIR/service-report-notify/core.mjs" ]; then log "service-report-notify/core.mjs md5 $(md5sum "$DIR/service-report-notify/core.mjs" | cut -d' ' -f1) (want f1dc58c43351f9b25a0d4b40d1210645)"
  else log "service-report-notify/core.mjs not on the server (the deploy writes it)"; fi
  if [ -d "$DIR/$FN" ]; then log "$FN already deployed: $(cd "$DIR/$FN" && md5sum index.ts core.mjs 2>/dev/null | tr '\n' ' ')"; else log "$FN not deployed yet"; fi
  exit 0
fi

if [ "${1:-}" = "--rollback" ]; then
  BK=${2:?backup dir}; [ -d "$BK" ] || die "no backup dir $BK"
  if [ -d "$BK/$FN.old" ]; then rm -rf "${DIR:?}/${FN:?}"; cp -a "$BK/$FN.old" "$DIR/$FN"; log "restored the previous $FN"; else rm -rf "${DIR:?}/${FN:?}"; log "removed $DIR/$FN"; fi
  if [ -f "$BK/shared.written" ]; then rm -f "${DIR:?}/service-report-notify/core.mjs"; rmdir "${DIR:?}/service-report-notify" 2>/dev/null || true; log "removed the helper this script had written"; fi
  if [ -f "$BK/override.bak" ]; then cp -a "$BK/override.bak" "$(cat "$BK/override.path")"; log "restored $(cat "$BK/override.path")"; fi
  recreate; log "rollback done ($ENVF kept)"; exit 0
fi

# ---------- pre-flight (nothing is written before all of it passes) ----------
TMP=$(mktemp -d); trap 'rm -rf "${TMP:?}"' EXIT
# >>> embedded files# >>> embedded files >>>
base64 -d > "$TMP/IDX" <<'B64'
aW1wb3J0ICJqc3I6QHN1cGFiYXNlL2Z1bmN0aW9ucy1qcy9lZGdlLXJ1bnRpbWUuZC50cyI7CmltcG9ydCB7IGNyZWF0ZUNsaWVudCB9IGZyb20gIm5wbTpAc3VwYWJhc2Uvc3VwYWJhc2UtanNAMiI7CmltcG9ydCB7IHNlbmRFbWFpbCB9IGZyb20gIi4uL3NlcnZpY2UtcmVwb3J0LW5vdGlmeS9jb3JlLm1qcyI7CmltcG9ydCB7IG1haWxFbnYsIG5vdGlmeSwgcGFyc2VCb2R5IH0gZnJvbSAiLi9jb3JlLm1qcyI7CgovLyDCq9i32YTYqCDYqti52K/ZitmEwrsgZS1tYWlsIChtaWdyYXRpb24gMjAyNjEyMTU0MDAwMDAsIGhlbHAgJ21vZGlmaWNhdGlvbi1yZXF1ZXN0JykuIFBPU1Qge2lkfSB3aXRoIHRoZSBkYXNoYm9hcmQgdXNlcidzIEpXVCwgcmlnaHQgYWZ0ZXIKLy8gbW9kaWZpY2F0aW9uX3JlcXVlc3Rfc3VibWl0ICh0aGUgZW1wbG95ZWUpIG9yIGFmdGVyIMKr2KPYudivINin2YTYpdix2LPYp9mEwrsgKGEgbWFuYWdlcikuCi8vICAgMS4gY2FsbGVyIEpXVCDihpIgbW9kaWZpY2F0aW9uX3JlcXVlc3Rfbm90aWZ5X2FsbG93ZWQoaWQpOiB0aGUgb25lIHdobyBzZW50IGl0IChub3Qgc2VudCB5ZXQpIG9yIGEgbWFuYWdlci4KLy8gICAyLiBzZXJ2aWNlIHJvbGUg4oaSIG1vZGlmaWNhdGlvbl9yZXF1ZXN0X21haWxfY2xhaW0oaWQpOiB0b2tlbiArIG51bWJlciArIG5hbWUgLyBzY3JlZW4gLyBicmFuY2ggLyB0aW1lICsgdGhlIEZVTEwgcmVxdWVzdCB0ZXh0IHdpdGggbG9uZwovLyAgICAgIGRpZ2l0IHJ1bnMgbWFza2VkIChvd25lciAyMDI2LTEyLTE1KS4gTm8gc2NyZWVuc2hvdC4KLy8gICAzLiBlLW1haWwgdG8gTU9ESUZJQ0FUSU9OX01BSUxfVE8gKGRlZmF1bHQgc3dudy1yZXZpZXdlckBtdXNlLmFpKSB0aHJvdWdoIHRoZSBwcm92aWRlciB0aGUgc2VydmVyIGFscmVhZHkgaGFzIChzYW1lIGhlbHBlciBhbmQgc2VjcmV0Ci8vICAgICAgTkFNRVMgYXMgc2VydmljZS1yZXBvcnQtbm90aWZ5OiBHTUFJTF9DTElFTlRfSUQgLyBHTUFJTF9DTElFTlRfU0VDUkVUIC8gR01BSUxfUkVGUkVTSF9UT0tFTiAvIEdNQUlMX0ZST00sIG9yIENPTlRSQUNUSU5HX0VNQUlMX0ZST00KLy8gICAgICAob3IgTU9ESUZJQ0FUSU9OX01BSUxfRlJPTSkgKyBSRVNFTkRfQVBJX0tFWSAvIEJSRVZPX0FQSV9LRVkgLyBTRU5ER1JJRF9BUElfS0VZKS4KLy8gICA0LiBzZXJ2aWNlIHJvbGUg4oaSIG1vZGlmaWNhdGlvbl9yZXF1ZXN0X21haWxfcmVzdWx0KGlkLCB0b2tlbiwgb2ssIGNvZGUpLiBObyBwcm92aWRlciBjb25maWd1cmVkIOKGkiAnZmFpbGVkJyAoRU1BSUxfTk9UX0NPTkZJR1VSRUQpOyB0aGUKLy8gICAgICByZXF1ZXN0IHN0YXlzIHNhdmVkIGFuZCBhIG1hbmFnZXIgcmUtc2VuZHMgaXQgbGF0ZXIuIE5vIGtleSBpcyBldmVyIHJldHVybmVkIG9yIGxvZ2dlZC4KY29uc3QgY29ycyA9IHsKICAiQWNjZXNzLUNvbnRyb2wtQWxsb3ctT3JpZ2luIjogIioiLAogICJBY2Nlc3MtQ29udHJvbC1BbGxvdy1IZWFkZXJzIjogImF1dGhvcml6YXRpb24sIHgtY2xpZW50LWluZm8sIGFwaWtleSwgY29udGVudC10eXBlIiwKICAiQWNjZXNzLUNvbnRyb2wtQWxsb3ctTWV0aG9kcyI6ICJQT1NULCBPUFRJT05TIiwKfTsKY29uc3QganNvbiA9IChiOiB1bmtub3duLCBzdGF0dXMgPSAyMDApID0+IG5ldyBSZXNwb25zZShKU09OLnN0cmluZ2lmeShiKSwgeyBzdGF0dXMsIGhlYWRlcnM6IHsgLi4uY29ycywgIkNvbnRlbnQtVHlwZSI6ICJhcHBsaWNhdGlvbi9qc29uIiB9IH0pOwpmdW5jdGlvbiBzZXJ2aWNlS2V5KCk6IHN0cmluZyB8IG51bGwgewogIGNvbnN0IHJhdyA9IERlbm8uZW52LmdldCgiU1VQQUJBU0VfU0VDUkVUX0tFWVMiKTsKICBpZiAocmF3KSB7IHRyeSB7IGNvbnN0IHAgPSBKU09OLnBhcnNlKHJhdyk7IGlmICh0eXBlb2YgcD8uZGVmYXVsdCA9PT0gInN0cmluZyIgJiYgcC5kZWZhdWx0KSByZXR1cm4gcC5kZWZhdWx0OyB9IGNhdGNoIHsgLyogbGVnYWN5ICovIH0gfQogIHJldHVybiBEZW5vLmVudi5nZXQoIlNVUEFCQVNFX1NFUlZJQ0VfUk9MRV9LRVkiKSB8fCBudWxsOwp9CgpEZW5vLnNlcnZlKGFzeW5jIChyZXEpID0+IHsKICBpZiAocmVxLm1ldGhvZCA9PT0gIk9QVElPTlMiKSByZXR1cm4gbmV3IFJlc3BvbnNlKCJvayIsIHsgaGVhZGVyczogY29ycyB9KTsKICBpZiAocmVxLm1ldGhvZCAhPT0gIlBPU1QiKSByZXR1cm4ganNvbih7IGVycm9yOiAiTUVUSE9EX05PVF9BTExPV0VEIiB9LCA0MDUpOwogIGNvbnN0IGF1dGggPSByZXEuaGVhZGVycy5nZXQo
IkF1dGhvcml6YXRpb24iKSB8fCAiIjsKICBpZiAoIWF1dGguc3RhcnRzV2l0aCgiQmVhcmVyICIpKSByZXR1cm4ganNvbih7IGVycm9yOiAiVU5BVVRIT1JJWkVEIiB9LCA0MDEpOwogIGxldCBib2R5OwogIHRyeSB7IGJvZHkgPSBwYXJzZUJvZHkoYXdhaXQgcmVxLmpzb24oKSk7IH0gY2F0Y2ggeyByZXR1cm4ganNvbih7IGVycm9yOiAiSU5WQUxJRF9SRVFVRVNUIiB9LCA0MDApOyB9CiAgY29uc3QgdXJsID0gRGVuby5lbnYuZ2V0KCJTVVBBQkFTRV9VUkwiKSEsIGtleSA9IHNlcnZpY2VLZXkoKTsKICBpZiAoIWtleSkgcmV0dXJuIGpzb24oeyBlcnJvcjogIlNFUlZFUl9OT1RfQ09ORklHVVJFRCIgfSwgNTAwKTsKICBjb25zdCB1c2VyID0gY3JlYXRlQ2xpZW50KHVybCwgRGVuby5lbnYuZ2V0KCJTVVBBQkFTRV9BTk9OX0tFWSIpISwgeyBnbG9iYWw6IHsgaGVhZGVyczogeyBBdXRob3JpemF0aW9uOiBhdXRoIH0gfSwgYXV0aDogeyBwZXJzaXN0U2Vzc2lvbjogZmFsc2UgfSB9KTsKICBjb25zdCBzdmMgPSBjcmVhdGVDbGllbnQodXJsLCBrZXksIHsgYXV0aDogeyBwZXJzaXN0U2Vzc2lvbjogZmFsc2UgfSB9KTsKICBjb25zdCBnZXQgPSAobjogc3RyaW5nKSA9PiBEZW5vLmVudi5nZXQobikgfHwgIiI7CiAgY29uc3Qgb3V0ID0gYXdhaXQgbm90aWZ5KGJvZHkuaWQsIHsKICAgIGFsbG93ZWQ6IGFzeW5jIChpZDogc3RyaW5nKSA9PiB7IGNvbnN0IHIgPSBhd2FpdCB1c2VyLnJwYygibW9kaWZpY2F0aW9uX3JlcXVlc3Rfbm90aWZ5X2FsbG93ZWQiLCB7IHBfaWQ6IGlkIH0pOyByZXR1cm4gIXIuZXJyb3IgJiYgci5kYXRhID09PSB0cnVlOyB9LAogICAgY2xhaW06IGFzeW5jIChpZDogc3RyaW5nKSA9PiB7IGNvbnN0IHIgPSBhd2FpdCBzdmMucnBjKCJtb2RpZmljYXRpb25fcmVxdWVzdF9tYWlsX2NsYWltIiwgeyBwX2lkOiBpZCB9KTsgaWYgKHIuZXJyb3IpIHRocm93IG5ldyBFcnJvcigiQ0xBSU1fRkFJTEVEIik7IHJldHVybiByLmRhdGE7IH0sCiAgICBzZW5kOiAodG86IHN0cmluZywgbXNnOiB1bmtub3duKSA9PiBzZW5kRW1haWwobWFpbEVudihnZXQpLCB0bywgbXNnKSwKICAgIHJlc3VsdDogYXN5bmMgKGlkOiBzdHJpbmcsIHRva2VuOiBzdHJpbmcsIG9rOiBib29sZWFuLCBjb2RlOiBzdHJpbmcgfCBudWxsKSA9PiB7IGF3YWl0IHN2Yy5ycGMoIm1vZGlmaWNhdGlvbl9yZXF1ZXN0X21haWxfcmVzdWx0IiwgeyBwX2lkOiBpZCwgcF90b2tlbjogdG9rZW4sIHBfb2s6IG9rLCBwX2Vycm9yOiBjb2RlIH0pOyB9LAogICAgdG86IGdldCgiTU9ESUZJQ0FUSU9OX01BSUxfVE8iKSwKICAgIGRhc2hib2FyZFVybDogZ2V0KCJEQVNIQk9BUkRfVVJMIikgfHwgdW5kZWZpbmVkLAogIH0pLmNhdGNoKCgpID0+ICh7IGh0dHA6IDUwMCwgYm9keTogeyBlcnJvcjogIlNFUlZFUl9FUlJPUiIgfSB9KSk7CiAgcmV0dXJuIGpzb24ob3V0LmJvZHksIG91dC5odHRwKTsKfSk7Cg==
B64
[ "$(md5sum "$TMP/IDX" | cut -d' ' -f1)" = 860f5197e7eec8575bbec69c2731dfa1 ] || die "embedded supabase/functions/modification-request-notify/index.ts md5 mismatch"
base64 -d > "$TMP/CORE" <<'B64'
Ly8gUHVyZSBoZWxwZXJzIGZvciBtb2RpZmljYXRpb24tcmVxdWVzdC1ub3RpZnkgKHRlc3RhYmxlIGluIG5vZGU7IGltcG9ydGVkIGJ5IGluZGV4LnRzKS4gVGhlIGUtbWFpbCBpdHNlbGYgZ29lcyB0aHJvdWdoIHRoZSBTQU1FCi8vIHByb3ZpZGVyIGhlbHBlciBhcyBzZXJ2aWNlLXJlcG9ydC1ub3RpZnkgKEdtYWlsIE9BdXRoIC8gUmVzZW5kIC8gQnJldm8gLyBTZW5kR3JpZCDigJQgd2hpY2hldmVyIHNlY3JldHMgdGhlIHNlcnZlciBhbHJlYWR5IGhhcykuCmNvbnN0IFVVSUQ9L15bMC05YS1mXXs4fS1bMC05YS1mXXs0fS1bMC05YS1mXXs0fS1bMC05YS1mXXs0fS1bMC05YS1mXXsxMn0kL2k7CmV4cG9ydCBjb25zdCBERUZBVUxUX1RPPSJzd253LXJldmlld2VyQG11c2UuYWkiOwpleHBvcnQgY29uc3QgREFTSEJPQVJEX1VSTD0iaHR0cHM6Ly9tb2hhbWVkYWJkZWxhYWxodWIuZ2l0aHViLmlvL1NTTVBELVN3bnctU29jaWFsLU1lZGlhLVByZHVjdGlvbi1EYXNoYm9hcmQvIjsKY29uc3QgRU1BSUw9L15bXlxzQDw+IiddK0BbXlxzQDw+IiddK1wuW15cc0A8PiInXSskLzsKZXhwb3J0IGZ1bmN0aW9uIHBhcnNlQm9keShiKXsKICBpZighYnx8dHlwZW9mIGIhPT0ib2JqZWN0Iil0aHJvdyBuZXcgRXJyb3IoIklOVkFMSURfQk9EWSIpOwogIGlmKCFVVUlELnRlc3QoU3RyaW5nKGIuaWR8fCIiKSkpdGhyb3cgbmV3IEVycm9yKCJJTlZBTElEX0lEIik7CiAgcmV0dXJuIHtpZDpTdHJpbmcoYi5pZCl9Owp9Ci8vIE1PRElGSUNBVElPTl9NQUlMX1RPIChvcHRpb25hbCkgb3ZlcnJpZGVzIHRoZSByZXZpZXdlciBhZGRyZXNzOyBhbnl0aGluZyB0aGF0IGlzIG5vdCBvbmUgcGxhaW4gYWRkcmVzcyBmYWxscyBiYWNrIHRvIHRoZSBkZWZhdWx0CmV4cG9ydCBmdW5jdGlvbiByZWNpcGllbnQodil7Y29uc3Qgcz1TdHJpbmcodnx8IiIpLnRyaW0oKTtyZXR1cm4gRU1BSUwudGVzdChzKT9zOkRFRkFVTFRfVE87fQpjb25zdCBlc2M9KHMpPT5TdHJpbmcocz09bnVsbD8iIjpzKS5yZXBsYWNlKC8mL2csIiZhbXA7IikucmVwbGFjZSgvPC9nLCImbHQ7IikucmVwbGFjZSgvPi9nLCImZ3Q7IikucmVwbGFjZSgvIi9nLCImcXVvdDsiKTsKY29uc3Qgb25lTGluZT0ocyxuKT0+U3RyaW5nKHM9PW51bGw/IiI6cykucmVwbGFjZSgvW1xyXG5cdF0rL2csIiAiKS5yZXBsYWNlKC9ccysvZywiICIpLnRyaW0oKS5zbGljZSgwLG4pOwpleHBvcnQgZnVuY3Rpb24gZm10VGltZShpc28pewogIHRyeXtyZXR1cm4gbmV3IERhdGUoaXNvKS50b0xvY2FsZVN0cmluZygiZW4tR0IiLHt0aW1lWm9uZToiQWZyaWNhL0NhaXJvIix5ZWFyOiJudW1lcmljIixtb250aDoiMi1kaWdpdCIsZGF5OiIyLWRpZ2l0Iixob3VyOiIyLWRpZ2l0IixtaW51dGU6IjItZGlnaXQiLGhvdXIxMjpmYWxzZX0pKyIgKENhaXJvKSI7fQogIGNhdGNoKF8pe3JldHVybiBTdHJpbmcoaXNvfHwiIik7fQp9Ci8vIGMgPSB0aGUgY2xhaW0gcm93IChudW1iZXIsIGNyZWF0ZWRfYnlfbmFtZSArIGNyZWF0ZWRfYnlfdGl0bGUg4oCUIHRoZSBzZW5kZXIncyBmdWxsIG5hbWUsIG5ldmVyIG1hc2tlZCAob3duZXIgMjAyNi0xMi0xNSksIHNjcmVlbl9sYWJlbCwgc2NyZWVuLCBicmFuY2hfbmFtZSwgY3JlYXRlZF9hdCwgdGV4dCwgaGFzX2ltYWdlKS4gVGhlIEZVTEwgcmVxdWVzdCB0ZXh0Ci8vIChvd25lciAyMDI2LTEyLTE1OyAyMDAwIGxldHRlcnMgYXQgbW9zdCwgbGluZSBicmVha3Mga2VwdCkgd2l0aCBsb25nIGRpZ2l0IHJ1bnMgbWFza2VkIGJ5IHRoZSBzZXJ2ZXIg4oCUIG1hc2tlZCBhZ2FpbiBoZXJlIGluIGNhc2UuIE5vIGltYWdlLgpleHBvcnQgZnVuY3Rpb24gYnVpbGRFbWFpbChjLGRhc2hib2FyZFVybD1EQVNIQk9BUkRfVVJMKXsKICBjb25zdCBudW09IiMiK1N0cmluZyhOdW1iZXIoYy5udW1iZXIpfHwwKTsKICBjb25zdCBtYXNrPShzKT0+U3RyaW5nKHMpLnJlcGxhY2UoL1swLTldezYsfS9nLCLigKLigKLigKLigKLigKLigKIiKS5yZXBsYWNlKC9b2aAt2aldezYsfS9nLCLigKLigKLigKLigKLigKLigKIiKTsKICBjb25zdCBib2R5PW1hc2soU3RyaW5nKGMudGV4dD09bnVsbD8iIjpjLnRleHQpLnJlcGxhY2UoL1xyXG4/L2csIlxuIikudHJpbSgpLnNsaWNlKDAsMjAwMCkpOwogIGNvbnN0IG5hbWU9b25lTGluZShjLmNyZWF0ZWRfYnlfbmFtZSwyMDApfHwi4oCUIix0aXRsZT1vbmVMaW5lKGMuY3JlYXRlZF9ieV90aXRsZSwxMjApLHdobz10aXRsZT9uYW1lKyIg4oCUICIrdGl0bGU6bmFtZSxzY3JlZW49
b25lTGluZShjLnNjcmVlbl9sYWJlbHx8Yy5zY3JlZW4sMTIwKXx8IuKAlCIsYnJhbmNoPW9uZUxpbmUoYy5icmFuY2hfbmFtZSw4MCl8fCLigJQiLHdoZW49Zm10VGltZShjLmNyZWF0ZWRfYXQpOwogIGNvbnN0IHN1YmplY3Q9Iti32YTYqCDYqti52K/ZitmEICIrbnVtKyhuYW1lIT09IuKAlCI/IiDZhdmGICIrbmFtZToiIikrIiDigJQgIitzY3JlZW47CiAgY29uc3Qgcm93cz1bWyLYsdmC2YUg2KfZhNi32YTYqCIsbnVtXSxbItin2YTZhNmKINi32YTYqCIsd2hvXSxbItin2YTYtNin2LTYqSIsc2NyZWVuXSxbItin2YTZgdix2LkiLGJyYW5jaF0sWyLYp9mE2YjZgtiqIix3aGVuXSxbItmB2YrZhyDYtdmI2LHYqdifIixjLmhhc19pbWFnZT8i2KPZitmI2YcgKNi52YTZiSDYp9mE2K/Yp9i02KjZiNix2K8g2KjYs9iMINmF2LQg2YHZiiDYp9mE2KXZitmF2YrZhCkiOiLZhNijIl1dOwogIGNvbnN0IHRleHQ9WyLYt9mE2Kgg2KrYudiv2YrZhCDYrNiv2YrYryDZhdmGINin2YTYr9in2LTYqNmI2LHYryIsIiJdLmNvbmNhdChyb3dzLm1hcChyPT5yWzBdKyI6ICIrclsxXSksWyIiLCLZhti1INin2YTYt9mE2Kg6Iixib2R5LCIiLCLYp9mE2LfZhNioINmI2KfZhNi12YjYsdipINi52YTZiSDYp9mE2K/Yp9i02KjZiNix2K8gKNin2YTZhdin2YTZgyDZiNin2YTYpdiv2KfYsdipKTogIitkYXNoYm9hcmRVcmwsItmF2YXZhtmI2Lkg2KjZitin2YbYp9iqINmF2LHYttmJINmB2Yog2KfZhNi32YTYqNin2KouIl0pLmpvaW4oIlxuIik7CiAgY29uc3QgaHRtbD0nPGRpdiBkaXI9InJ0bCIgc3R5bGU9ImZvbnQtZmFtaWx5OlRhaG9tYSxBcmlhbCxzYW5zLXNlcmlmO2xpbmUtaGVpZ2h0OjEuOCI+PHA+PGI+2LfZhNioINiq2LnYr9mK2YQg2KzYr9mK2K8g2YXZhiDYp9mE2K/Yp9i02KjZiNix2K88L2I+PC9wPjx0YWJsZSBzdHlsZT0iYm9yZGVyLWNvbGxhcHNlOmNvbGxhcHNlIj4nKwogICAgcm93cy5tYXAocj0+Jzx0cj48dGQgc3R5bGU9InBhZGRpbmc6MnB4IDEwcHg7Y29sb3I6IzU1NjU3QSI+Jytlc2MoclswXSkrJzwvdGQ+PHRkIHN0eWxlPSJwYWRkaW5nOjJweCAxMHB4Ij4nK2VzYyhyWzFdKSsnPC90ZD48L3RyPicpLmpvaW4oIiIpKwogICAgJzwvdGFibGU+PHA+PGI+2YbYtSDYp9mE2LfZhNioOjwvYj48L3A+PGRpdiBzdHlsZT0id2hpdGUtc3BhY2U6cHJlLXdyYXA7Ym9yZGVyOjFweCBzb2xpZCAjRTNFOEYyO2JvcmRlci1yYWRpdXM6OHB4O3BhZGRpbmc6OHB4IDEwcHgiPicrZXNjKGJvZHkpKyc8L2Rpdj48cD7Yp9mE2LfZhNioINmI2KfZhNi12YjYsdipINi52YTZiSA8YSBocmVmPSInK2VzYyhkYXNoYm9hcmRVcmwpKyciPtin2YTYr9in2LTYqNmI2LHYrzwvYT4gKNin2YTZhdin2YTZgyDZiNin2YTYpdiv2KfYsdipKS48L3A+PHAgc3R5bGU9ImNvbG9yOiM1NTY1N0E7Zm9udC1zaXplOjEycHgiPtmF2YXZhtmI2Lkg2KjZitin2YbYp9iqINmF2LHYttmJINmB2Yog2KfZhNi32YTYqNin2KouPC9wPjwvZGl2Pic7CiAgcmV0dXJuIHtzdWJqZWN0LHRleHQsaHRtbH07Cn0KLy8gUHJvdmlkZXIgKG1haW4gY2hhdCAyMDI2LTEyLTE1OiB0aGUgZXhpc3RpbmcgUmVzZW5kIGFjY291bnQpLiBUaGUgc2hhcmVkIGhlbHBlciBwaWNrcyBHbWFpbCBmaXJzdCB3aGVuZXZlciBhbGwgZm91ciBHTUFJTF8qIGFyZQovLyBzZXQgKHRoZXkgYXJlLCBmb3IgdGhlIEhSIGludml0YXRpb25zKSwgc28gaGVyZSBSZXNlbmQgd2lucyB3aGVuIFJFU0VORF9BUElfS0VZICsgYSBzZW5kZXIgYXJlIHRoZXJlOyBNT0RJRklDQVRJT05fTUFJTF9QUk9WSURFUgovLyAoImdtYWlsIiB8ICJyZXNlbmQiLCBub3QgYSBzZWNyZXQpIG92ZXJyaWRlcy4gT25seSB0aGUgY2hvc2VuIHByb3ZpZGVyJ3Mgc2V0dGluZ3MgYXJlIGhhbmRlZCB0byB0aGUgaGVscGVyLgpleHBvcnQgZnVuY3Rpb24gbWFpbEVudihnZXQpewogIGNvbnN0IGc9KG4pPT5TdHJpbmcoZ2V0KG4pfHwiIikudHJpbSgpOwogIGNvbnN0IGVudj17CiAgICBmcm9tOmcoIk1PRElGSUNBVElPTl9NQUlMX0ZST00iKXx8ZygiQ09OVFJBQ1RJTkdfRU1BSUxfRlJPTSIpLAogICAgcmVzZW5kOmcoIlJFU0VORF9BUElfS0VZIiksYnJldm86ZygiQlJFVk9fQVBJX0tFWSIpLHNlbmRncmlkOmcoIlNFTkRHUklEX0FQSV9LRVkiKSwKICAgIGdtYWlsOntpZDpnKCJHTUFJTF9DTElFTlRfSUQiKSxzZWNyZXQ6ZygiR01BSUxfQ0xJRU5UX1NFQ1JFVCIpLHJlZnJlc2g6ZygiR01BSUxfUkVGUkVTSF9UT0tFTiIpLGZyb206ZygiR01BSUxfRlJP
TSIpfSwKICB9OwogIGNvbnN0IHdhbnQ9ZygiTU9ESUZJQ0FUSU9OX01BSUxfUFJPVklERVIiKS50b0xvd2VyQ2FzZSgpOwogIGNvbnN0IG5vR21haWw9e2lkOiIiLHNlY3JldDoiIixyZWZyZXNoOiIiLGZyb206IiJ9OwogIGlmKHdhbnQ9PT0iZ21haWwiKXJldHVybiB7ZnJvbToiIixyZXNlbmQ6IiIsYnJldm86IiIsc2VuZGdyaWQ6IiIsZ21haWw6ZW52LmdtYWlsfTsKICBpZih3YW50PT09InJlc2VuZCIpcmV0dXJuIHtmcm9tOmVudi5mcm9tLHJlc2VuZDplbnYucmVzZW5kLGJyZXZvOiIiLHNlbmRncmlkOiIiLGdtYWlsOm5vR21haWx9OwogIGlmKGVudi5yZXNlbmQmJmVudi5mcm9tKWVudi5nbWFpbD1ub0dtYWlsOwogIHJldHVybiBlbnY7Cn0KLy8gVGhlIHdob2xlIGZsb3cgd2l0aCBpbmplY3RlZCBkZXBzICh0ZXN0ZWQgaW4gbm9kZSk6IGFsbG93ZWQ/IChjYWxsZXIgSldUKSDihpIgY2xhaW0gKHNlcnZpY2UpIOKGkiBzZW5kIOKGkiByZXN1bHQgKHNlcnZpY2UpLgpleHBvcnQgYXN5bmMgZnVuY3Rpb24gbm90aWZ5KGlkLGRlcHMpewogIGNvbnN0IG9rPWF3YWl0IGRlcHMuYWxsb3dlZChpZCk7CiAgaWYoIW9rKXJldHVybiB7aHR0cDo0MDMsYm9keTp7ZXJyb3I6Ik5PVF9BTExPV0VEX09SX05PVF9GT1VORCJ9fTsKICBjb25zdCBjPWF3YWl0IGRlcHMuY2xhaW0oaWQpOwogIGlmKCFjfHxjLnN0YXR1cyE9PSJyZWFkeSIpcmV0dXJuIHtodHRwOjIwMCxib2R5OntzdGF0dXM6YyYmYy5zdGF0dXN8fCJtaXNzaW5nIn19OwogIGxldCBzZW50OwogIHRyeXtzZW50PWF3YWl0IGRlcHMuc2VuZChyZWNpcGllbnQoZGVwcy50byksYnVpbGRFbWFpbChjLGRlcHMuZGFzaGJvYXJkVXJsfHxEQVNIQk9BUkRfVVJMKSk7fWNhdGNoKF8pe3NlbnQ9e29rOmZhbHNlLGNvZGU6IkVNQUlMX1NFTkRfRkFJTEVEIn07fQogIGNvbnN0IGNvZGU9c2VudCYmc2VudC5vaz9udWxsOlN0cmluZyhzZW50JiZzZW50LmNvZGV8fCJFTUFJTF9TRU5EX0ZBSUxFRCIpLnNsaWNlKDAsNjApOwogIGF3YWl0IGRlcHMucmVzdWx0KGlkLGMudG9rZW4sISEoc2VudCYmc2VudC5vayksY29kZSk7CiAgcmV0dXJuIHtodHRwOjIwMCxib2R5OnNlbnQmJnNlbnQub2s/e3N0YXR1czoic2VudCIsbnVtYmVyOmMubnVtYmVyfTp7c3RhdHVzOiJmYWlsZWQiLGNvZGUsbnVtYmVyOmMubnVtYmVyfX07Cn0K
B64
[ "$(md5sum "$TMP/CORE" | cut -d' ' -f1)" = a6bd3e42c31007cd2cddbc3832f7bf84 ] || die "embedded supabase/functions/modification-request-notify/core.mjs md5 mismatch"
base64 -d > "$TMP/SHARED" <<'B64'
Ly8gUHVyZSBoZWxwZXJzIGZvciBzZXJ2aWNlLXJlcG9ydC1ub3RpZnkgKHRlc3RhYmxlIGluIG5vZGU7IGltcG9ydGVkIGJ5IGluZGV4LnRzKS4KY29uc3QgVVVJRD0vXlswLTlhLWZdezh9LVswLTlhLWZdezR9LVswLTlhLWZdezR9LVswLTlhLWZdezR9LVswLTlhLWZdezEyfSQvaTsKZXhwb3J0IGNvbnN0IFBPUlRBTF9VUkw9Imh0dHBzOi8vbW9oYW1lZGFiZGVsYWFsaHViLmdpdGh1Yi5pby9TU01QRC1Td253LVNvY2lhbC1NZWRpYS1QcmR1Y3Rpb24tRGFzaGJvYXJkL3BhdGllbnQtcG9ydGFsLyI7CmV4cG9ydCBmdW5jdGlvbiBwYXJzZUJvZHkoYil7CiAgaWYoIWJ8fHR5cGVvZiBiIT09Im9iamVjdCIpdGhyb3cgbmV3IEVycm9yKCJJTlZBTElEX0JPRFkiKTsKICBpZighVVVJRC50ZXN0KFN0cmluZyhiLndvcmtzcGFjZXx8IiIpKXx8IVVVSUQudGVzdChTdHJpbmcoYi5vcmRlcnx8IiIpKSl0aHJvdyBuZXcgRXJyb3IoIklOVkFMSURfSURTIik7CiAgcmV0dXJuIHt3b3Jrc3BhY2U6U3RyaW5nKGIud29ya3NwYWNlKSxvcmRlcjpTdHJpbmcoYi5vcmRlcil9Owp9Ci8vIE5vIG1lZGljYWwgZGV0YWlscywgbm8gc2VydmljZSBuYW1lOiBvbmx5IHRoYXQgc29tZXRoaW5nIG5ldyBpcyB3YWl0aW5nIGluIHRoZSBwb3J0YWwuCmV4cG9ydCBmdW5jdGlvbiBidWlsZEVtYWlsKHBvcnRhbFVybD1QT1JUQUxfVVJMKXsKICBjb25zdCBzdWJqZWN0PSLYqtmC2LHZitixINis2K/ZitivINmB2Yog2YXZhNmB2YMg4oCUINmF2LHYp9mD2LIgU3dudyI7CiAgY29uc3QgdGV4dD1bItij2YfZhNin2Ysg2KjYrdi22LHYqtmD2IwiLCIiLCLYqtmFINix2YHYuSDYqtmC2LHZitixINis2K/ZitivINmB2Yog2YXZhNmB2YMg2KjZhdix2KfZg9iyIFN3bncuIiwi2YTYudix2LbZh9iMINiz2KzZkdmEINin2YTYr9iu2YjZhCDYpdmE2Ykg2KjZiNin2KjYqSDYp9mE2YXYsdmK2LYg2YXZhiDYp9mE2LHYp9io2Lcg2KfZhNiq2KfZhNmKOiIscG9ydGFsVXJsLCIiLCLZhNmE2KfYs9iq2YHYs9in2LEg2KrZiNin2LXZhCDZhdi5INin2YTZhdix2YPYsi4iLCLZhdix2KfZg9iyIFN3bnciXS5qb2luKCJcbiIpOwogIGNvbnN0IGVzYz0ocyk9PlN0cmluZyhzKS5yZXBsYWNlKC8mL2csIiZhbXA7IikucmVwbGFjZSgvPC9nLCImbHQ7IikucmVwbGFjZSgvPi9nLCImZ3Q7IikucmVwbGFjZSgvIi9nLCImcXVvdDsiKTsKICBjb25zdCBodG1sPWA8ZGl2IGRpcj0icnRsIiBzdHlsZT0iZm9udC1mYW1pbHk6VGFob21hLEFyaWFsLHNhbnMtc2VyaWY7bGluZS1oZWlnaHQ6MS44Ij48cD7Yo9mH2YTYp9mLINio2K3Yttix2KrZg9iMPC9wPjxwPtiq2YUg2LHZgdi5INiq2YLYsdmK2LEg2KzYr9mK2K8g2YHZiiDZhdmE2YHZgyDYqNmF2LHYp9mD2LIgU3dudy48L3A+PHA+2YTYudix2LbZh9iMINiz2KzZkdmEINin2YTYr9iu2YjZhCDYpdmE2YkgPGEgaHJlZj0iJHtlc2MocG9ydGFsVXJsKX0iPtio2YjYp9io2Kkg2KfZhNmF2LHZiti2PC9hPi48L3A+PHA+2YTZhNin2LPYqtmB2LPYp9ixINiq2YjYp9i12YQg2YXYuSDYp9mE2YXYsdmD2LIuPGJyPtmF2LHYp9mD2LIgU3dudzwvcD48L2Rpdj5gOwogIHJldHVybiB7c3ViamVjdCx0ZXh0LGh0bWx9Owp9CmV4cG9ydCBmdW5jdGlvbiBzZW5kZXJFbWFpbChmcm9tKXtjb25zdCBtPVN0cmluZyhmcm9tfHwiIikubWF0Y2goLzwoW14+XSspPi8pO3JldHVybiBtP21bMV06U3RyaW5nKGZyb218fCIiKTt9CmV4cG9ydCBmdW5jdGlvbiBwaWNrUHJvdmlkZXIoZW52KXsKICBpZihlbnYuZ21haWwmJmVudi5nbWFpbC5pZCYmZW52LmdtYWlsLnNlY3JldCYmZW52LmdtYWlsLnJlZnJlc2gmJmVudi5nbWFpbC5mcm9tKXJldHVybiB7bmFtZToiZ21haWwifTsKICBpZighZW52LmZyb20pcmV0dXJuIHtlcnJvcjoiRU1BSUxfRlJPTV9OT1RfQ09ORklHVVJFRCJ9OwogIGlmKGVudi5yZXNlbmQpcmV0dXJuIHtuYW1lOiJyZXNlbmQifTsKICBpZihlbnYuYnJldm8pcmV0dXJuIHtuYW1lOiJicmV2byJ9OwogIGlmKGVudi5zZW5kZ3JpZClyZXR1cm4ge25hbWU6InNlbmRncmlkIn07CiAgcmV0dXJuIHtlcnJvcjoiRU1BSUxfTk9UX0NPTkZJR1VSRUQifTsKfQpjb25zdCBiNjQ9KHN0cik9Pntjb25zdCB1PW5ldyBUZXh0RW5jb2RlcigpLmVuY29kZShzdHIpO2xldCBiPSIiO2Zvcihjb25zdCB4IG9mIHUpYis9U3RyaW5nLmZyb21DaGFyQ29kZSh4KTtyZXR1cm4gYnRvYShiKTt9Owpjb25zdCBiNjR1cmw9KHN0cik9PmI2NChzdHIpLnJlcGxhY2UoL1wrL2csIi0iKS5yZXBs
YWNlKC9cLy9nLCJfIikucmVwbGFjZSgvPSskLywiIik7CmV4cG9ydCBmdW5jdGlvbiBidWlsZE1pbWUoZnJvbSx0byxtc2cpewogIHJldHVybiBbIkZyb206ICIrZnJvbSwiVG86ICIrdG8sIlN1YmplY3Q6ID0/VVRGLTg/Qj8iK2I2NChtc2cuc3ViamVjdCkrIj89IiwiTUlNRS1WZXJzaW9uOiAxLjAiLCJDb250ZW50LVR5cGU6IHRleHQvaHRtbDsgY2hhcnNldD1VVEYtOCIsIkNvbnRlbnQtVHJhbnNmZXItRW5jb2Rpbmc6IGJhc2U2NCIsIiIsYjY0KG1zZy5odG1sKV0uam9pbigiXHJcbiIpOwp9CmFzeW5jIGZ1bmN0aW9uIHNlbmRHbWFpbChnLHRvLG1zZyxmZXRjaEltcGwpewogIGNvbnN0IHQ9YXdhaXQgZmV0Y2hJbXBsKCJodHRwczovL29hdXRoMi5nb29nbGVhcGlzLmNvbS90b2tlbiIse21ldGhvZDoiUE9TVCIsaGVhZGVyczp7IkNvbnRlbnQtVHlwZSI6ImFwcGxpY2F0aW9uL3gtd3d3LWZvcm0tdXJsZW5jb2RlZCJ9LGJvZHk6bmV3IFVSTFNlYXJjaFBhcmFtcyh7Y2xpZW50X2lkOmcuaWQsY2xpZW50X3NlY3JldDpnLnNlY3JldCxyZWZyZXNoX3Rva2VuOmcucmVmcmVzaCxncmFudF90eXBlOiJyZWZyZXNoX3Rva2VuIn0pLnRvU3RyaW5nKCl9KTsKICBpZighdC5vaylyZXR1cm4ge29rOmZhbHNlLGNvZGU6IkVNQUlMX1NFTkRfRkFJTEVEIixwcm92aWRlcjoiZ21haWwiLHN0YXR1czp0LnN0YXR1c307CiAgY29uc3QgdG9rPShhd2FpdCB0Lmpzb24oKSkuYWNjZXNzX3Rva2VuOwogIGNvbnN0IHI9YXdhaXQgZmV0Y2hJbXBsKCJodHRwczovL2dtYWlsLmdvb2dsZWFwaXMuY29tL2dtYWlsL3YxL3VzZXJzL21lL21lc3NhZ2VzL3NlbmQiLHttZXRob2Q6IlBPU1QiLGhlYWRlcnM6e0F1dGhvcml6YXRpb246IkJlYXJlciAiK3RvaywiQ29udGVudC1UeXBlIjoiYXBwbGljYXRpb24vanNvbiJ9LGJvZHk6SlNPTi5zdHJpbmdpZnkoe3JhdzpiNjR1cmwoYnVpbGRNaW1lKGcuZnJvbSx0byxtc2cpKX0pfSk7CiAgaWYoIXIub2spcmV0dXJuIHtvazpmYWxzZSxjb2RlOiJFTUFJTF9TRU5EX0ZBSUxFRCIscHJvdmlkZXI6ImdtYWlsIixzdGF0dXM6ci5zdGF0dXN9OwogIHJldHVybiB7b2s6dHJ1ZSxwcm92aWRlcjoiZ21haWwifTsKfQpleHBvcnQgYXN5bmMgZnVuY3Rpb24gc2VuZEVtYWlsKGVudix0byxtc2csZmV0Y2hJbXBsPWZldGNoKXsKICBjb25zdCBwPXBpY2tQcm92aWRlcihlbnYpO2lmKHAuZXJyb3IpcmV0dXJuIHtvazpmYWxzZSxjb2RlOnAuZXJyb3J9OwogIGlmKHAubmFtZT09PSJnbWFpbCIpe3RyeXtyZXR1cm4gYXdhaXQgc2VuZEdtYWlsKGVudi5nbWFpbCx0byxtc2csZmV0Y2hJbXBsKTt9Y2F0Y2goZSl7cmV0dXJuIHtvazpmYWxzZSxjb2RlOiJFTUFJTF9TRU5EX0ZBSUxFRCIscHJvdmlkZXI6ImdtYWlsIn07fX0KICBjb25zdCBzZW5kZXI9c2VuZGVyRW1haWwoZW52LmZyb20pO2xldCByOwogIHRyeXsKICAgIGlmKHAubmFtZT09PSJyZXNlbmQiKXI9YXdhaXQgZmV0Y2hJbXBsKCJodHRwczovL2FwaS5yZXNlbmQuY29tL2VtYWlscyIse21ldGhvZDoiUE9TVCIsaGVhZGVyczp7QXV0aG9yaXphdGlvbjpgQmVhcmVyICR7ZW52LnJlc2VuZH1gLCJDb250ZW50LVR5cGUiOiJhcHBsaWNhdGlvbi9qc29uIn0sYm9keTpKU09OLnN0cmluZ2lmeSh7ZnJvbTplbnYuZnJvbSx0bzpbdG9dLHN1YmplY3Q6bXNnLnN1YmplY3QsdGV4dDptc2cudGV4dCxodG1sOm1zZy5odG1sfSl9KTsKICAgIGVsc2UgaWYocC5uYW1lPT09ImJyZXZvIilyPWF3YWl0IGZldGNoSW1wbCgiaHR0cHM6Ly9hcGkuYnJldm8uY29tL3YzL3NtdHAvZW1haWwiLHttZXRob2Q6IlBPU1QiLGhlYWRlcnM6eyJhcGkta2V5IjplbnYuYnJldm8sIkNvbnRlbnQtVHlwZSI6ImFwcGxpY2F0aW9uL2pzb24iLGFjY2VwdDoiYXBwbGljYXRpb24vanNvbiJ9LGJvZHk6SlNPTi5zdHJpbmdpZnkoe3NlbmRlcjp7bmFtZToiU3dudyBDbGluaWNzIixlbWFpbDpzZW5kZXJ9LHRvOlt7ZW1haWw6dG99XSxzdWJqZWN0Om1zZy5zdWJqZWN0LHRleHRDb250ZW50Om1zZy50ZXh0LGh0bWxDb250ZW50Om1zZy5odG1sfSl9KTsKICAgIGVsc2Ugcj1hd2FpdCBmZXRjaEltcGwoImh0dHBzOi8vYXBpLnNlbmRncmlkLmNvbS92My9tYWlsL3NlbmQiLHttZXRob2Q6IlBPU1QiLGhlYWRlcnM6e0F1dGhvcml6YXRpb246YEJlYXJlciAke2Vudi5zZW5kZ3JpZH1gLCJDb250ZW50LVR5cGUiOiJhcHBsaWNhdGlvbi9qc29uIn0sYm9keTpKU09OLnN0cmluZ2lmeSh7cGVyc29uYWxpemF0aW9uczpbe3RvOlt7ZW1haWw6
dG99XX1dLGZyb206e2VtYWlsOnNlbmRlcixuYW1lOiJTd253IENsaW5pY3MifSxzdWJqZWN0Om1zZy5zdWJqZWN0LGNvbnRlbnQ6W3t0eXBlOiJ0ZXh0L3BsYWluIix2YWx1ZTptc2cudGV4dH0se3R5cGU6InRleHQvaHRtbCIsdmFsdWU6bXNnLmh0bWx9XX0pfSk7CiAgfWNhdGNoKGUpe3JldHVybiB7b2s6ZmFsc2UsY29kZToiRU1BSUxfU0VORF9GQUlMRUQiLHByb3ZpZGVyOnAubmFtZX07fQogIGlmKCFyLm9rKXJldHVybiB7b2s6ZmFsc2UsY29kZToiRU1BSUxfU0VORF9GQUlMRUQiLHByb3ZpZGVyOnAubmFtZSxzdGF0dXM6ci5zdGF0dXN9OwogIHJldHVybiB7b2s6dHJ1ZSxwcm92aWRlcjpwLm5hbWV9Owp9Cg==
B64
[ "$(md5sum "$TMP/SHARED" | cut -d' ' -f1)" = f1dc58c43351f9b25a0d4b40d1210645 ] || die "embedded supabase/functions/service-report-notify/core.mjs md5 mismatch"
# <<< embedded files <<<
log "embedded files md5 OK · functions dir $DIR · stack $STACK · container $C"
command -v python3 >/dev/null || die "python3 is needed to edit $OV safely"
[ -f "$OV" ] || die "no docker-compose.override.yml in $STACK"
python3 - "$OV" <<'PY' || die "no «functions» service in $OV"
import re,sys
L=open(sys.argv[1]).read().split('\n')
sys.exit(0 if any(re.match(r'^(\s+)functions:\s*(#.*)?$',l) for l in L) else 1)
PY
SHARED_ACT=keep
if [ -f "$DIR/service-report-notify/core.mjs" ]; then
  [ "$(md5sum "$DIR/service-report-notify/core.mjs" | cut -d' ' -f1)" = f1dc58c43351f9b25a0d4b40d1210645 ] \
    || die "service-report-notify/core.mjs on the server differs from this version — not overwriting another function's file. Nothing written."
else SHARED_ACT=write; fi

# ---------- 1) backup + the function ----------
mkdir -p "$BACKUPS"; chmod 700 "$BACKUPS"
BK=$(mktemp -d "$BACKUPS/$FN-$(date +%Y%m%d-%H%M%S)-XXXX"); chmod 700 "$BK"; log "backup dir: $BK"
if [ -d "$DIR/$FN" ]; then cp -a "$DIR/$FN" "$BK/$FN.old"; fi
mkdir -p "$DIR/$FN"; install -m 0644 "$TMP/IDX" "$DIR/$FN/index.ts"; install -m 0644 "$TMP/CORE" "$DIR/$FN/core.mjs"
[ "$(md5sum "$DIR/$FN/index.ts" | cut -d' ' -f1)" = 860f5197e7eec8575bbec69c2731dfa1 ] && [ "$(md5sum "$DIR/$FN/core.mjs" | cut -d' ' -f1)" = a6bd3e42c31007cd2cddbc3832f7bf84 ] \
  || die "written md5 mismatch — roll back with: --rollback $BK"
log "wrote $DIR/$FN/index.ts + core.mjs"
if [ "$SHARED_ACT" = write ]; then
  mkdir -p "$DIR/service-report-notify"; install -m 0644 "$TMP/SHARED" "$DIR/service-report-notify/core.mjs"; touch "$BK/shared.written"
  log "wrote the shared mail helper $DIR/service-report-notify/core.mjs (no index.ts: not deployed as a function by this script)"
else log "shared mail helper service-report-notify/core.mjs already there (same md5)"; fi

# ---------- 2) the owner's env file → env_file ----------
if [ -f "$ENVF" ]; then
  chmod 600 "$ENVF"
  log "$ENVF (0600) has NAMES: $(cut -d= -f1 "$ENVF" | grep -E '^[A-Z_]+$' | tr '\n' ' ')"
  cp -a "$OV" "$BK/override.bak"; echo "$OV" > "$BK/override.path"
  python3 - "$OV" modification-mail.env <<'PY' || die "could not add env_file to $OV — roll back with: --rollback $BK"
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
            if re.match(r'^\s+-\s',L[k]): last=k; li=len(L[k])-len(L[k].lstrip())
            elif L[k].strip(): break
        if any(L[k].strip().lstrip('- ').strip('"\'')==name for k in range(e+1,last+1)): sys.exit(0)
        L.insert(last+1,' '*(li if li is not None else eind+2)+'- '+name)
open(path,'w').write('\n'.join(L))
PY
  grep -q "modification-mail.env" "$OV" || die "env_file not added — roll back with: --rollback $BK"
  log "override: modification-mail.env is in the functions service's env_file"
  compose config >/dev/null 2>&1 || die "docker compose config is invalid after the change — roll back with: --rollback $BK"
else
  log "WARN: $ENVF does not exist — skipped. Requests still save; the e-mail shows EMAIL_NOT_CONFIGURED until the owner makes the file"
  log "      (MODIFICATION_MAIL_FROM=… and, only if the container has no RESEND_API_KEY, RESEND_API_KEY=…) and this script runs again."
fi

# ---------- 3) reload + checks (no e-mail is sent) ----------
recreate
log "mail setting NAMES in the container: $(mail_names)"
if has_name RESEND_API_KEY && { has_name MODIFICATION_MAIL_FROM || has_name CONTRACTING_EMAIL_FROM; }; then log "provider: Resend ready ✓"
elif has_name GMAIL_FROM && has_name GMAIL_CLIENT_ID; then log "WARN: no Resend key + sender — the function will use the Gmail settings"
else log "WARN: no provider configured — requests save, the e-mail shows EMAIL_NOT_CONFIGURED"; fi
URL="$API/functions/v1/$FN"; CODE=000
for i in $(seq 1 20); do
  CODE=$(curl -s -o /dev/null -w '%{http_code}' -A swnw-deploy-check -X POST "$URL" -H 'Content-Type: application/json' -d '{"id":"00000000-0000-4000-8000-000000000000"}' || true)
  [ "$CODE" = 401 ] && break; sleep 2
done
[ "$CODE" = 401 ] || die "POST without a token answered $CODE (want 401) — roll back with: --rollback $BK"
log "POST without a token → 401 ✓"
ANON=$(docker exec "$C" printenv SUPABASE_ANON_KEY 2>/dev/null || true)
if [ -n "$ANON" ]; then
  OUT=$(curl -s -A swnw-deploy-check -X POST "$URL" -H 'Content-Type: application/json' -H "apikey: $ANON" -H "Authorization: Bearer $ANON" \
        -d '{"id":"00000000-0000-4000-8000-000000000000"}' || true)
  case "$OUT" in *NOT_ALLOWED_OR_NOT_FOUND*) log "POST with the anon key → refused by the function itself ✓ (it runs; nothing sent)";;
    *) die "POST with the anon key answered: $OUT (want NOT_ALLOWED_OR_NOT_FOUND) — roll back with: --rollback $BK";; esac
else log "WARN: SUPABASE_ANON_KEY not readable in the container — skipped the anon check"; fi
log "DONE. Backup: $BK. The first real «طلب تعديل» sends the first e-mail; its status shows on the managers' screen («الإيميل اتبعت ✓» / «أعد الإرسال»)."
