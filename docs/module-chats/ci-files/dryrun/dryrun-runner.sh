#!/usr/bin/env bash
# swnw dry-run runner (owner 2026-12-07 «خلّي الشاتات تجرّب بنفسها»). Runs as swnw from a user timer every minute.
#
# Chats push SQL files to the branch dryrun-requests of the PUBLIC dashboard repo (requests-dryrun/<name>.sql); this
# reads that branch anonymously (no token, no write access anywhere on GitHub), and runs each new or changed file ONCE:
#   - sql-guard.py first (refused = reported, never run);
#   - against the COPY database ssmpd_dryrun (never production) as dryrun_runner (no superuser), inside BEGIN … ROLLBACK,
#     statement_timeout 60s, idle-in-transaction 120s, the whole file 150s; a watchdog kills its session after that.
# The result goes to $RESULTS/<name>.txt (the main chat relays it for now).
#
#   dryrun-runner.sh           process new requests
#   dryrun-runner.sh --check   print what would run, run nothing
set -euo pipefail
REPO_URL="${REPO_URL:-https://github.com/mohamedabdelaalhub/SSMPD-Swnw-Social-Media-Prduction-Dashboard.git}"
BRANCH="${BRANCH:-dryrun-requests}"
BASE="${BASE:-$HOME/dryrun}"
MIRROR="$BASE/mirror.git"; RESULTS="${RESULTS:-$BASE/results}"; DONE="$BASE/done"
HERE="$(cd "$(dirname "$0")" && pwd)"; GUARD="${GUARD:-$HERE/sql-guard.py}"
export PGDATABASE="${PGDATABASE:-ssmpd_dryrun}" PGUSER="${PGUSER:-dryrun_runner}"
STOP="${STOP:-$HOME/.config/swnw/dryrun.off}"
MAX_PER_RUN="${MAX_PER_RUN:-5}"; FILE_TIMEOUT="${FILE_TIMEOUT:-150}"; MAX_OUT="${MAX_OUT:-200000}"
CHECK=0; [ "${1:-}" = "--check" ] && CHECK=1
say() { echo "dryrun: $*"; }

mkdir -p "$BASE" "$RESULTS" "$DONE"
exec 9>"$BASE/lock"; flock -n 9 || { say "another run is in progress"; exit 0; }
[ -e "$STOP" ] && { say "stopped ($STOP exists)"; exit 0; }
[ "$PGDATABASE" = "ssmpd_dryrun" ] || [ -n "${ALLOW_OTHER_DB:-}" ] || { say "refusing: PGDATABASE is $PGDATABASE, not the copy"; exit 1; }

[ -d "$MIRROR" ] || git init -q --bare "$MIRROR"
if ! timeout 60 git -C "$MIRROR" fetch -q --depth 1 "$REPO_URL" "+refs/heads/$BRANCH:refs/heads/$BRANCH" 2>/dev/null; then
  say "no branch $BRANCH yet (or GitHub unreachable)"; exit 0
fi
commit=$(git -C "$MIRROR" rev-parse "refs/heads/$BRANCH")

n=0
while read -r mode type blob path; do
  [ "$type" = blob ] || continue
  name=$(basename "$path")
  [[ "$path" == requests-dryrun/*.sql && "$name" =~ ^[a-z0-9][a-z0-9._-]{0,80}\.sql$ ]] || continue
  [ -e "$DONE/$blob" ] && continue
  [ "$n" -ge "$MAX_PER_RUN" ] && { say "more requests waiting (next run)"; break; }
  n=$((n+1))
  if [ "$CHECK" = 1 ]; then say "would run $name (${blob:0:7})"; continue; fi

  work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
  git -C "$MIRROR" cat-file blob "$blob" > "$work/req.sql"
  out="$RESULTS/${name%.sql}.txt"
  {
    echo "file: requests-dryrun/$name"; echo "blob: $blob  (branch $BRANCH @ ${commit:0:12})"
    echo "ran:  $(date -u +%FT%TZ) on $PGDATABASE as $PGUSER — everything rolled back"
  } > "$work/head.txt"
  if reasons=$(python3 -I "$GUARD" "$work/req.sql"); then
    app="dryrun:${name:0:40}"
    set +e
    { printf '\\set ON_ERROR_STOP 1\nset statement_timeout = %s;\nset idle_in_transaction_session_timeout = %s;\nset lock_timeout = %s;\nbegin;\n' "'60s'" "'120s'" "'5s'"
      cat "$work/req.sql"; printf '\n;\nrollback;\n'; } \
      | PGAPPNAME="$app" timeout --kill-after=5 "$FILE_TIMEOUT" psql -X -q --no-psqlrc -P pager=off -v ON_ERROR_STOP=1 > "$work/out.txt" 2>&1
    rc=$?
    set -e
    if [ "$rc" = 124 ] || [ "$rc" = 137 ]; then
      verdict="TIMEOUT (> ${FILE_TIMEOUT}s)"
      PGAPPNAME=dryrun-watchdog psql -X -q -t -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name = '$app' and pid <> pg_backend_pid()" >/dev/null 2>&1 || true
    elif [ "$rc" = 0 ]; then verdict="OK (exit 0)"; else verdict="ERROR (psql exit $rc)"; fi
  else
    verdict="REFUSED by sql-guard (not run)"; printf '%s\n' "$reasons" > "$work/out.txt"
  fi
  { cat "$work/head.txt"; echo "verdict: $verdict"; echo "----"; head -c "$MAX_OUT" "$work/out.txt"; } > "$out.tmp" && mv -f "$out.tmp" "$out"
  : > "$DONE/$blob"
  say "$name (${blob:0:7}): $verdict → $out"
  rm -rf "$work"; trap - EXIT
done < <(git -C "$MIRROR" ls-tree -r "refs/heads/$BRANCH" -- requests-dryrun/)
[ "$n" = 0 ] && say "nothing new (${commit:0:7})"
exit 0
