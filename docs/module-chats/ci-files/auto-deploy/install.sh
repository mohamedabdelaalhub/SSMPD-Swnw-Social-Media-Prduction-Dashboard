#!/usr/bin/env bash
# Install the swnw auto-deploy user timer (run as swnw, from the bridge). Idempotent. --dry-run installs the timer in
# dry-run mode (it only logs «would request …») — use that for the first day, then run install.sh again without it.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$HOME/.local/bin" "$HOME/.config/systemd/user" "$HOME/.config/swnw"
install -m 0755 "$here/auto-deploy.sh" "$HOME/.local/bin/swnw-auto-deploy.sh"
install -m 0644 "$here/swnw-auto-deploy.timer" "$HOME/.config/systemd/user/"
sed "s|ExecStart=.*|ExecStart=%h/.local/bin/swnw-auto-deploy.sh${1:+ $1}|" "$here/swnw-auto-deploy.service" > "$HOME/.config/systemd/user/swnw-auto-deploy.service"
systemctl --user daemon-reload
systemctl --user enable --now swnw-auto-deploy.timer
echo "--- one check now (dry run):"; "$HOME/.local/bin/swnw-auto-deploy.sh" --dry-run || true
systemctl --user list-timers swnw-auto-deploy.timer --no-pager
echo "logs: journalctl --user -u swnw-auto-deploy -n 50 · stop: touch ~/.config/swnw/auto-deploy.off · off for good: systemctl --user disable --now swnw-auto-deploy.timer"
