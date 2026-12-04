#!/usr/bin/env bash
# Installs Chromium + its OS libraries for Playwright on a GitHub Actions runner (tests.yml, fast-lane.yml).
#
#   bash scripts/ci-install-chromium.sh [SECONDS_PER_ATTEMPT]   (default 900)
#
# Why (2026-12-04): three different runner failures broke browser shards:
#   1. the runner's own background apt-get held /var/lib/dpkg/lock-frontend for > 5 min -> "exit code 100" x3;
#   2. a slow Azure apt mirror (one font package ~2 min) -> `timeout 300` killed the install mid-way, which left
#      dpkg locked / half-configured, so every retry failed at once with "exit code 100";
#   3. earlier, a hung mirror ate a 40-min shard (no per-attempt cap at all).
# So: apt waits for the lock instead of failing and retries downloads; each attempt has a generous cap; and before a
# retry we kill any leftover apt/dpkg and finish the half-done configuration, so the retry starts clean.
set -u
per_attempt="${1:-900}"

# The runner's Microsoft apt source answers 403 / unsigned since 2026-11-26 and breaks `apt-get update`.
sudo rm -f /etc/apt/sources.list.d/microsoft-prod.list || true

# Applies to the apt-get that `playwright install --with-deps` runs: wait up to 10 min for a lock held by another
# apt process (instead of exit 100 at once), and retry flaky downloads.
printf 'DPkg::Lock::Timeout "600";\nAcquire::Retries "5";\nAcquire::http::Timeout "60";\n' \
  | sudo tee /etc/apt/apt.conf.d/99-ci-retries >/dev/null

heal_apt() {
  # A killed install leaves apt-get/dpkg children running or dpkg half-configured; clean both up.
  sudo pkill -9 -x apt-get || true
  sudo pkill -9 -x dpkg || true
  sleep 2
  sudo dpkg --configure -a || true
}

for attempt in 1 2 3; do
  timeout -k 30 "$per_attempt" npx playwright install --with-deps chromium && exit 0
  echo "Chromium install failed (attempt $attempt of 3); repairing apt/dpkg before retrying..."
  heal_apt
  sleep 15
done
echo "Chromium install failed 3 times." >&2
exit 1
