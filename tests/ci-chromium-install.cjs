// ci:fast
// CI browser shards kept failing on the runner, not on our code (2026-12-04): a background apt-get held the dpkg lock,
// a slow mirror made `timeout 300` kill the install mid-way and leave dpkg half-configured, and every retry then failed
// at once with "exit code 100". scripts/ci-install-chromium.sh is the one place that installs Chromium in CI.
// This test keeps both workflows on it and keeps its safeguards in place.
const fs = require('fs'), path = require('path'), assert = require('assert');
const root = path.join(__dirname, '..');
const read = f => fs.readFileSync(path.join(root, f), 'utf8');
const sh = read('scripts/ci-install-chromium.sh');
for (const [what, re] of [
  ['drops the broken Microsoft apt source', /rm -f \/etc\/apt\/sources\.list\.d\/microsoft-prod\.list/],
  ['apt waits for a held lock instead of failing', /DPkg::Lock::Timeout "\d+"/],
  ['apt retries downloads', /Acquire::Retries "\d+"/],
  ['kills leftover apt-get', /pkill -9 -x apt-get/],
  ['kills leftover dpkg', /pkill -9 -x dpkg/],
  ['finishes a half-done dpkg configuration', /dpkg --configure -a/],
  ['3 attempts', /for attempt in 1 2 3/],
  ['each attempt is capped (and killed if it ignores TERM)', /timeout -k \d+ "\$per_attempt" npx playwright install --with-deps chromium/],
]) assert.match(sh, re, 'scripts/ci-install-chromium.sh: ' + what);
// The repair runs between attempts (after a failure), never before the first one.
assert.ok(sh.indexOf('heal_apt\n') > sh.indexOf('npx playwright install'), 'heal_apt must run after a failed attempt');
for (const [wf, min] of [['.github/workflows/tests.yml', 600], ['.github/workflows/fast-lane.yml', 300]]) {
  const y = read(wf);
  assert.ok(!/npx playwright install/.test(y), wf + ' must install Chromium only through scripts/ci-install-chromium.sh');
  const m = y.match(/bash scripts\/ci-install-chromium\.sh (\d+)/);
  assert.ok(m, wf + ' must call scripts/ci-install-chromium.sh');
  assert.ok(+m[1] >= min, wf + `: ${m[1]}s per attempt is too short (a slow mirror needs minutes; minimum ${min}s)`);
}
console.log('ci-chromium-install: OK');
