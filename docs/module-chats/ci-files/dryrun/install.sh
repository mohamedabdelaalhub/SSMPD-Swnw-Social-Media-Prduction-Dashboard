#!/usr/bin/env bash
# Install the dry-run runner as swnw (from the bridge). Idempotent. Needs: the copy database ssmpd_dryrun with
# after-restore.sql applied, and a way for swnw to connect as dryrun_runner (~/.pgpass or peer/ident map) —
# check with:  psql -X -d ssmpd_dryrun -U dryrun_runner -c 'select current_user, current_database()'
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); lib="$HOME/.local/lib/swnw-dryrun"
mkdir -p "$lib" "$HOME/.config/systemd/user" "$HOME/.config/swnw"
install -m 0755 "$here/dryrun-runner.sh" "$here/sql-guard.py" "$lib/"
install -m 0644 "$here/swnw-dryrun.service" "$here/swnw-dryrun.timer" "$HOME/.config/systemd/user/"
psql -X -d ssmpd_dryrun -U dryrun_runner -tAc "select 'connect ok: '||current_user||' @ '||current_database()||', superuser='||(select rolsuper from pg_roles where rolname=current_user)"
systemctl --user daemon-reload
systemctl --user enable --now swnw-dryrun.timer
"$lib/dryrun-runner.sh" --check || true
echo "results: ~/dryrun/results/ · logs: journalctl --user -u swnw-dryrun -n 50 · stop: touch ~/.config/swnw/dryrun.off"
