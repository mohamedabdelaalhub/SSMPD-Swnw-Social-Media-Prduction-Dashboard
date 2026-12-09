#!/usr/bin/env bash
# swnw auto-deploy (owner 2026-12-07 «فعّل النشر التلقائي»). Runs as the unprivileged user swnw from a user timer
# every minute. It never deploys by itself: when main has a new, settled commit it writes the request file that the
# root updater (dash-update.sh, path unit) already watches — exactly what the bridge does by hand today.
#
#   auto-deploy.sh            decide and, if due, write update-now.req
#   auto-deploy.sh --dry-run  print the decision only (use this for the first day)
#
# Never requests when: the stop file exists; main tip == deployed sha (status.json current_sha); the updater is running;
# the updater already stopped on this tip (last_result needs-review / blocked = waiting for the owner, failed = not
# retried automatically); this script already requested this tip once; the last request was < MIN_GAP seconds ago.
# Waits for «Stamp versions» on the tip (public GitHub API, no token): deploy when that run is completed and main has
# not moved meanwhile; no such run after NO_RUN_WAIT seconds → deploy anyway; API unreachable → after API_DOWN_WAIT.
set -euo pipefail
REPO_URL="${REPO_URL:-https://github.com/mohamedabdelaalhub/SSMPD-Swnw-Social-Media-Prduction-Dashboard.git}"
STATUS="${STATUS:-/var/lib/swnw-dashboard/status.json}"
REQ="${REQ:-/var/lib/swnw-dashboard/requests/update-now.req}"
STATE="${STATE:-$HOME/.local/state/swnw-auto-deploy}"
STOP="${STOP:-$HOME/.config/swnw/auto-deploy.off}"
API="${API:-https://api.github.com/repos/mohamedabdelaalhub/SSMPD-Swnw-Social-Media-Prduction-Dashboard}"
NO_RUN_WAIT="${NO_RUN_WAIT:-120}"     # no «Stamp versions» run for the tip after 2 min → deploy
API_DOWN_WAIT="${API_DOWN_WAIT:-300}" # GitHub API unreachable / rate-limited → deploy after 5 min
MIN_GAP="${MIN_GAP:-300}"             # at most one request per 5 min
DRY=0; [ "${1:-}" = "--dry-run" ] && DRY=1
NOW="${NOW:-$(date +%s)}"

mkdir -p "$STATE"
exec 9>"$STATE/lock"; flock -n 9 || { echo "another run is in progress"; exit 0; }
say() { echo "auto-deploy: $*"; }

[ -e "$STOP" ] && { say "stopped ($STOP exists)"; exit 0; }

tip=$(timeout 30 git ls-remote "$REPO_URL" refs/heads/main 2>/dev/null | awk '{print $1}' || true)
[[ "$tip" =~ ^[0-9a-f]{40}$ ]] || { say "could not read main tip"; exit 0; }

# /var/lib/swnw-dashboard/status.json: {"running": bool, "last_result": "ok|needs-review|failed|blocked|dry-run-ok",
# "current_sha", "available_sha", "previous_sha", ...}
read -r deployed hold < <(python3 - "$STATUS" "$tip" <<'PY'
import json, sys
try: d = json.load(open(sys.argv[1]))
except Exception as e: print("-", "status.json-unreadable"); sys.exit()
tip = sys.argv[2]; res = str(d.get("last_result") or "")
hold = "-"
if d.get("running") is True: hold = "running"
elif d.get("available_sha") == tip and res in ("needs-review", "blocked", "failed"): hold = "last_result=" + res + "-on-this-tip"
print(d.get("current_sha") or "-", hold)
PY
)
[ "$hold" != "-" ] && { say "holding: $hold (tip ${tip:0:7})"; exit 0; }
[ "$tip" = "$deployed" ] && { say "up to date (${tip:0:7})"; exit 0; }

# how long has main been at this tip?
read -r seen_sha seen_at 2>/dev/null < "$STATE/first_seen" || { seen_sha=""; seen_at=0; }
if [ "$seen_sha" != "$tip" ]; then echo "$tip $NOW" > "$STATE/first_seen"; seen_at=$NOW; fi
age=$(( NOW - seen_at ))

read -r last_sha last_at 2>/dev/null < "$STATE/last_request" || { last_sha=""; last_at=0; }
[ "$last_sha" = "$tip" ] && { say "${tip:0:7} was already requested once — not again (the bridge can request it by hand)"; exit 0; }
gap=$(( NOW - last_at ))
[ "$gap" -lt "$MIN_GAP" ] && { say "last request ${gap}s ago (< ${MIN_GAP}s) — waiting"; exit 0; }

# «Stamp versions» for this tip (public API, no token; only called while a new tip waits, so well under 60/h)
stamp=$( { timeout 20 curl -fsS "$API/actions/runs?head_sha=$tip&event=push&per_page=20" 2>/dev/null || true; } | python3 -c '
import json, sys
try: runs = json.load(sys.stdin)["workflow_runs"]
except Exception: print("api-down"); sys.exit()
r = [x for x in runs if x.get("name") == "Stamp versions"]
print("none" if not r else (r[0]["status"] + ":" + str(r[0].get("conclusion"))))')
case "$stamp" in
  completed:success|completed:skipped) why="stamp ${stamp#completed:}" ;;
  completed:*) say "Stamp versions on ${tip:0:7} ended ${stamp#completed:} — not deploying unstamped files; fix or request by hand"; exit 0 ;;
  none) [ "$age" -lt "$NO_RUN_WAIT" ] && { say "new tip ${tip:0:7}, no Stamp run yet (${age}s/${NO_RUN_WAIT}s)"; exit 0; }; why="no stamp run after ${age}s" ;;
  api-down) [ "$age" -lt "$API_DOWN_WAIT" ] && { say "new tip ${tip:0:7}, GitHub API unreachable (${age}s/${API_DOWN_WAIT}s)"; exit 0; }; why="API unreachable, waited ${age}s" ;;
  *) say "new tip ${tip:0:7}, Stamp versions $stamp — waiting"; exit 0 ;;
esac
# the stamp run may have just pushed its commit: deploy only if main is still at this tip
tip2=$(timeout 30 git ls-remote "$REPO_URL" refs/heads/main 2>/dev/null | awk '{print $1}' || true)
[ "$tip2" = "$tip" ] || { say "main moved ${tip:0:7} → ${tip2:0:7} meanwhile — next run"; exit 0; }

if [ "$DRY" = 1 ]; then say "DRY-RUN: would request ${tip:0:7} (deployed ${deployed:0:7}; $why)"; exit 0; fi
# the exact format the control page writes (dash-update.sh checks it): one line «update-now <epoch>»
tmp="$(dirname "$REQ")/.update-now.$$"
printf 'update-now %s\n' "$NOW" > "$tmp" && mv -f "$tmp" "$REQ"
echo "$tip $NOW" > "$STATE/last_request"
say "requested ${tip:0:7} (deployed ${deployed:0:7}; $why)"
