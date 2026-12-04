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
#
# Cache first (owner 2026-12-04, «الـshards ما تسطّبش Chromium من الصفر كل مرة»): the workflows restore
# ~/.cache/ms-playwright (the browser) and ~/.cache/ci-apt-archives (the .deb files) with actions/cache. The fast path
# below then downloads nothing: it installs only the OS packages this runner is missing, and proves Chromium really
# launches. If anything in it fails, the full install below runs exactly as before.
set -u
per_attempt="${1:-900}"
apt_cache="$HOME/.cache/ci-apt-archives"

# The runner's Microsoft apt source answers 403 / unsigned since 2026-11-26 and breaks `apt-get update`.
sudo rm -f /etc/apt/sources.list.d/microsoft-prod.list || true

# Applies to the apt-get that `playwright install --with-deps` runs: wait up to 10 min for a lock held by another
# apt process (instead of exit 100 at once), and retry flaky downloads.
printf 'DPkg::Lock::Timeout "600";\nAcquire::Retries "5";\nAcquire::http::Timeout "60";\n' \
  | sudo tee /etc/apt/apt.conf.d/99-ci-retries >/dev/null
# Downloaded .deb files go to a folder actions/cache keeps between runs, so the next run needs no mirror download.
mkdir -p "$apt_cache/partial"
printf 'Dir::Cache::Archives "%s/";\n' "$apt_cache" | sudo tee /etc/apt/apt.conf.d/98-ci-archives >/dev/null

heal_apt() {
  # A killed install leaves apt-get/dpkg children running or dpkg half-configured; clean both up.
  sudo pkill -9 -x apt-get || true
  sudo pkill -9 -x dpkg || true
  sleep 2
  sudo dpkg --configure -a || true
}

chromium_launches() {
  timeout -k 10 120 node -e "require('playwright').chromium.launch().then(b => b.close()).catch(e => { console.error(e.message); process.exit(1); })"
}

fast_path() {
  # 1. The browser: already in ~/.cache/ms-playwright when the cache was restored for this Playwright version.
  timeout -k 30 300 npx playwright install chromium || return 1
  # 2. OS libraries and fonts: Playwright's own list, minus what this runner image already has.
  local pkgs missing="" p
  pkgs="$(npx playwright install-deps --dry-run chromium 2>/dev/null | grep -oE 'no-install-recommends [^"&]+' | cut -d' ' -f2-)"
  [ -n "$pkgs" ] || return 1
  for p in $pkgs; do dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'ok installed' || missing="$missing $p"; done
  echo "OS packages Playwright needs: $(echo $pkgs | wc -w); missing on this runner:$( [ -n "$missing" ] && echo "$missing" || echo ' none')"
  if [ -n "$missing" ]; then
    # From the cached .deb files with the image's package index first; only if that fails, refresh the index.
    timeout -k 30 300 sudo apt-get install -y --no-install-recommends $missing \
      || { timeout -k 30 "$per_attempt" sudo apt-get update && timeout -k 30 "$per_attempt" sudo apt-get install -y --no-install-recommends $missing; } \
      || return 1
  fi
  # 3. Proof, not trust: Chromium must start, or the full install runs.
  chromium_launches
}

keep_cache_readable() { sudo chown -R "$(id -u):$(id -g)" "$apt_cache" 2>/dev/null || true; }

start=$SECONDS
if fast_path; then keep_cache_readable; echo "Chromium ready from cache in $((SECONDS - start))s (fast path)"; exit 0; fi
echo "Fast path did not finish; full install (as before)..."
heal_apt

for attempt in 1 2 3; do
  timeout -k 30 "$per_attempt" npx playwright install --with-deps chromium && { keep_cache_readable; echo "Chromium ready in $((SECONDS - start))s (full install)"; exit 0; }
  echo "Chromium install failed (attempt $attempt of 3); repairing apt/dpkg before retrying..."
  heal_apt
  sleep 15
done
echo "Chromium install failed 3 times." >&2
exit 1
