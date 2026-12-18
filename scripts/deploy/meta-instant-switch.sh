#!/usr/bin/env bash
# Instant Messenger replies — ROLLOUT SWITCH (owner 2026-12-18). Sets META_INSTANT_REPLIES (+ META_INSTANT_PSIDS) for the edge FUNCTIONS service ONLY.
# Run as the server user «swnw» (has docker) — NO sudo:
#   bash meta-instant-switch.sh allowlist        # instant path only for the owner's test account (PSID read from the DB by this script)
#   bash meta-instant-switch.sh on               # instant path for everyone (keeps the PSID line as it is, ignored in «on»)
#   bash meta-instant-switch.sh off              # switch off (default behaviour)
#   bash meta-instant-switch.sh --inspect        # read-only: where the vars live, what the container sees (only these two names)
#   bash meta-instant-switch.sh --rollback DIR   # undo (DIR = the backup folder printed by the run)
# HOW THE TWO VARS REACH THE CONTAINER (same pattern as the vezeeta key on this server): their OWN env file «$STACK/meta-instant.env» (0600, contains ONLY these two keys),
# listed in the functions service's `env_file:` of «$STACK/docker-compose.override.yml». The override and the env file are backed up first (timestamped, 0700); the edit is idempotent
# (the env_file entry is added once; the two keys are rewritten in place). Nothing else in any file is read to the screen: only the two names are ever printed (the PSID masked).
# RESTART: ONLY the functions service («docker compose up -d --no-deps --force-recreate functions», from $STACK). Then: the container must see exactly the values we wrote,
# and the two smoke calls must answer (meta-comments POST no auth = own 401 AUTH_REQUIRED, meta-messenger-webhook GET = own 403 forbidden).
# ONE-LINE ROLLBACK (printed again at the end): bash meta-instant-switch.sh --rollback <backup dir>     — or simply: bash meta-instant-switch.sh off
# Env (optional): STACK_DIR (default /home/swnw/selfhost/supabase), CONTAINER (auto), DB_CONTAINER (auto), API (https://api.swnwclinics.com), SWNW_HOME (/home/swnw)
set -euo pipefail
STACK=${STACK_DIR:-/home/swnw/selfhost/supabase}; API=${API:-https://api.swnwclinics.com}; SWNW_HOME=${SWNW_HOME:-/home/swnw}; BACKUPS=$SWNW_HOME/swnw-deploy-backups
ENVF=$STACK/meta-instant.env; ENVNAME=meta-instant.env
log(){ printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die(){ log "STOP: $*"; exit 1; }
command -v docker >/dev/null || die "docker not found for $(id -un)"; docker ps >/dev/null 2>&1 || die "$(id -un) cannot use docker"
[ -f "$STACK/docker-compose.yml" ] || [ -f "$STACK/docker-compose.yaml" ] || die "no docker-compose.yml in $STACK (set STACK_DIR)"
OV=$STACK/docker-compose.override.yml; [ -f "$OV" ] || OV=$STACK/docker-compose.override.yaml; [ -f "$OV" ] || die "no docker-compose.override.yml in $STACK"
find_container(){ if [ -n "${CONTAINER:-}" ]; then echo "$CONTAINER"; return; fi; docker ps --format '{{.Names}} {{.Image}}' 2>/dev/null | awk '/edge-runtime|edge-functions/ {print $1; exit}'; }
find_db(){ if [ -n "${DB_CONTAINER:-}" ]; then echo "$DB_CONTAINER"; return; fi; docker ps --format '{{.Names}} {{.Image}}' 2>/dev/null | awk '$1 ~ /supabase-db|-db-|_db_/ || $2 ~ /supabase\/postgres/ {print $1; exit}'; }
compose_service(){ docker inspect -f '{{ index .Config.Labels "com.docker.compose.service" }}' "$1" 2>/dev/null || true; }
compose(){ (cd "$STACK" && if docker compose version >/dev/null 2>&1; then docker compose "$@"; else docker-compose "$@"; fi); }
C=$(find_container || true); [ -n "$C" ] || die "edge-functions container not found (set CONTAINER=name)"
SVC=$(compose_service "$C"); SVC=${SVC:-functions}
mask(){ local v=$1; [ ${#v} -gt 4 ] && echo "…${v: -4}" || echo "(short)"; }
seen(){ # only these two names, PSIDs masked
  local r p; r=$(docker exec "$C" printenv META_INSTANT_REPLIES 2>/dev/null || echo "(unset = off)"); p=$(docker exec "$C" printenv META_INSTANT_PSIDS 2>/dev/null || true)
  log "container sees META_INSTANT_REPLIES=$r · META_INSTANT_PSIDS entries=$(printf '%s' "$p" | tr ', ' '\n\n' | grep -c . || true)$( [ -n "$p" ] && echo " (last 4 of the first: $(mask "$(printf '%s' "$p" | tr ', ' '\n\n' | grep . | head -1)"))")"
}
recreate(){
  compose up -d --no-deps --force-recreate "$SVC" >/dev/null; log "recreated ONLY the service $SVC"
  local i; for i in $(seq 1 40); do C2=$(find_container || true); [ -n "$C2" ] && docker exec "$C2" true 2>/dev/null && { C=$C2; return 0; }; sleep 1; done
  die "edge-functions container did not come back"
}
smoke(){
  local c1 c2 t; t=$(mktemp -d)
  for i in $(seq 1 20); do
    c1=$(curl -s -o "$t/a" -w '%{http_code}' -X POST "$API/functions/v1/meta-comments" -H 'Content-Type: application/json' -d '{}' || true)
    c2=$(curl -s -o "$t/b" -w '%{http_code}' "$API/functions/v1/meta-messenger-webhook" || true)
    [ "$c1" = 401 ] && [ "$c2" = 403 ] && break; sleep 2
  done
  if [ "$c1" = 401 ] && grep -q AUTH_REQUIRED "$t/a" && [ "$c2" = 403 ] && grep -q forbidden "$t/b"; then log "smoke OK: meta-comments 401 AUTH_REQUIRED · webhook 403 forbidden"; rm -rf "$t"; else rm -rf "$t"; return 1; fi
}
case "${1:-}" in
  --inspect)
    log "stack $STACK · override $OV · container $C (service $SVC)"
    grep -q "$ENVNAME" "$OV" && log "override: $ENVNAME is in an env_file list ✓" || log "override: $ENVNAME NOT listed yet"
    [ -f "$ENVF" ] && log "$ENVF exists ($(stat -c '%a' "$ENVF")), keys: $(cut -d= -f1 "$ENVF" | tr '\n' ' ')" || log "$ENVF does not exist yet"
    seen; exit 0;;
  --rollback)
    BK=${2:?backup dir}; [ -d "$BK" ] || die "no backup dir $BK"
    [ -f "$BK/override.bak" ] && cp -a "$BK/override.bak" "$(cat "$BK/override.path")" && log "restored $(cat "$BK/override.path")"
    if [ -f "$BK/meta-instant.env.bak" ]; then cp -a "$BK/meta-instant.env.bak" "$ENVF"; chmod 600 "$ENVF"; log "restored $ENVF"; elif [ -f "$BK/no-envf" ]; then rm -f "$ENVF"; log "removed $ENVF (it did not exist before)"; fi
    recreate; seen; smoke || die "smoke failed after the rollback"; log "rollback done"; exit 0;;
  allowlist|on|off) MODE=$1;;
  *) die "usage: allowlist | on | off | --inspect | --rollback DIR";;
esac

# ---------- the test PSID (allowlist only): read from the DB, never pasted ----------
OLDP=""; [ -f "$ENVF" ] && OLDP=$(sed -n 's/^META_INSTANT_PSIDS=//p' "$ENVF" | head -1 | tr -d '"' || true)
PSID="$OLDP"
if [ "$MODE" = allowlist ]; then
  DB=$(find_db || true); [ -n "$DB" ] || die "db container not found (set DB_CONTAINER=name)"
  # the owner's test message: facebook inbound on dr_dina, conversation t_225850…, 05:45–05:50 Cairo on 2026-12-18; the PSID is public.social_messages.sender_id
  ROWS=$(docker exec -i "$DB" psql -U postgres -d postgres -X -At -c "set default_transaction_read_only=on" -c "select distinct sender_id from public.social_messages where brand='dr_dina' and platform='facebook' and not is_page and conversation_id like 't\\_225850%' and sent_at >= timestamptz '2026-12-18 05:45:00+02' and sent_at < timestamptz '2026-12-18 05:50:00+02' and sender_id is not null" 2>/dev/null | grep -v '^SET$' || true)
  N=$(printf '%s\n' "$ROWS" | grep -c . || true)
  [ "$N" = 1 ] || die "expected exactly ONE sender for the test message, found $N — nothing changed"
  PSID=$(printf '%s' "$ROWS" | tr -d '[:space:]'); case "$PSID" in *[!0-9]*|"") die "the sender id is not a plain number — nothing changed";; esac
  [ ${#PSID} -ge 5 ] && [ ${#PSID} -le 40 ] || die "the sender id has an odd length — nothing changed"
  log "test PSID read from the DB ($(mask "$PSID"))"
fi

# ---------- backup, write, edit the override (idempotent) ----------
mkdir -p "$BACKUPS"; chmod 700 "$BACKUPS"; BK=$BACKUPS/meta-instant-switch-$(date +%Y%m%d-%H%M%S)-$$; mkdir -p "$BK"; chmod 700 "$BK"
cp -a "$OV" "$BK/override.bak"; echo "$OV" > "$BK/override.path"
if [ -f "$ENVF" ]; then cp -a "$ENVF" "$BK/meta-instant.env.bak"; else touch "$BK/no-envf"; fi
log "backup dir: $BK"
TMPE=$(umask 077; mktemp "$STACK/.meta-instant.XXXXXX"); printf 'META_INSTANT_REPLIES=%s\nMETA_INSTANT_PSIDS=%s\n' "$MODE" "$PSID" > "$TMPE"; chmod 600 "$TMPE"; mv "$TMPE" "$ENVF"
log "wrote $ENVF (0600): META_INSTANT_REPLIES=$MODE, META_INSTANT_PSIDS entries=$([ -n "$PSID" ] && echo 1 || echo 0)"
python3 - "$OV" "$ENVNAME" <<'PY' || { log "could not edit the override — restoring"; cp -a "$BK/override.bak" "$OV"; die "override edit failed; nothing else changed. backup: $BK"; }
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
grep -q "$ENVNAME" "$OV" || die "env_file entry not added — roll back with: bash $0 --rollback $BK"
compose config >/dev/null 2>&1 || { log "docker compose config is invalid after the change — restoring"; cp -a "$BK/override.bak" "$OV"; die "restored the override, nothing restarted. backup: $BK"; }

# ---------- restart ONLY the functions service + checks ----------
recreate
WANT_R=$MODE; GOT_R=$(docker exec "$C" printenv META_INSTANT_REPLIES 2>/dev/null || true); GOT_P=$(docker exec "$C" printenv META_INSTANT_PSIDS 2>/dev/null || true)
{ [ "$GOT_R" = "$WANT_R" ] && [ "$GOT_P" = "$PSID" ]; } || die "the container does not see the values we wrote — roll back with: bash $0 --rollback $BK"
seen
smoke || { log "smoke FAILED — rolling back"; bash "$0" --rollback "$BK" || true; die "rolled back from $BK"; }
log "DONE ($MODE). ONE-LINE ROLLBACK: bash $0 --rollback $BK   (or: bash $0 off)"
