// ci:fast
// Browser shards should not install Chromium from scratch every time (owner 2026-12-04). The workflows restore the
// browser and the apt .deb files with actions/cache, and scripts/ci-install-chromium.sh takes a fast path that downloads
// nothing, installs only missing OS packages and PROVES Chromium launches — otherwise the old full install runs.
// This runs the real script with stand-ins for sudo/apt/npx/dpkg (nothing is installed on this machine) for three cases.
const fs = require('fs'), os = require('os'), path = require('path'), assert = require('assert');
const { spawnSync } = require('child_process');
const root = path.join(__dirname, '..');
const read = f => fs.readFileSync(path.join(root, f), 'utf8');

// 1. both workflows restore the cache BEFORE installing, keyed on the Playwright version (package-lock.json)
for (const wf of ['.github/workflows/tests.yml', '.github/workflows/fast-lane.yml']) {
  const y = read(wf);
  const c = y.indexOf('uses: actions/cache@v4'), i = y.indexOf('bash scripts/ci-install-chromium.sh');
  assert.ok(c > 0 && c < i, wf + ': actions/cache must come before the Chromium install');
  const block = y.slice(c, i);
  assert.ok(block.includes('~/.cache/ms-playwright') && block.includes('~/.cache/ci-apt-archives'), wf + ': caches the browser and the .deb files');
  assert.ok(/key: chromium-\$\{\{ runner\.os \}\}-\$\{\{ hashFiles\('package-lock\.json'\) \}\}/.test(block), wf + ': key follows the Playwright version');
}

// 2. the script itself, with stand-ins
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'chromium-cache-'));
const bin = path.join(tmp, 'bin'); fs.mkdirSync(bin);
const realNode = process.execPath;
const tool = (name, body) => fs.writeFileSync(path.join(bin, name), '#!/usr/bin/env bash\necho "' + name + ' $*" >> "$LOG"\n' + body + '\n', { mode: 0o755 });
tool('sudo', 'case "$1" in tee) cat > /dev/null;; rm|pkill|chown) ;; *) "$@";; esac');
tool('apt-get', 'exit 0');
tool('dpkg', 'exit 0');
tool('dpkg-query', 'for m in $MISSING; do [ "$m" = "${@: -1}" ] && exit 1; done; printf "install ok installed"');
tool('npx', `case "$*" in
  *"--dry-run"*) echo 'sh -c "apt-get update&& apt-get install -y --no-install-recommends libnss3 libgbm1 fonts-liberation"';;
  *"--with-deps"*) exit 0;;
  *) exit 0;;
esac`);
tool('node', `case "$*" in *chromium.launch*) exit "\${LAUNCH_RC:-0}";; esac; exec "${realNode}" "$@"`);
function run(env) {
  const log = path.join(tmp, 'log-' + Math.random().toString(36).slice(2)); fs.writeFileSync(log, '');
  const r = spawnSync('bash', [path.join(root, 'scripts/ci-install-chromium.sh'), '60'], { cwd: root, encoding: 'utf8',
    env: { ...process.env, PATH: bin + ':' + process.env.PATH, HOME: tmp, LOG: log, ...env } });
  return { ...r, calls: fs.readFileSync(log, 'utf8').split('\n').filter(Boolean) };
}
try {
  // a) cache restored, runner already has every OS package, Chromium launches → done, no apt, no full install
  let r = run({ MISSING: '' });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /fast path/);
  assert.match(r.stdout, /missing on this runner: none/);
  assert.ok(!r.calls.some(c => c.startsWith('apt-get ')), 'no apt at all when nothing is missing: ' + r.calls.join(' | '));
  assert.ok(!r.calls.some(c => c.includes('--with-deps')), 'no full install');
  assert.ok(r.calls.some(c => c.startsWith('node') && c.includes('chromium.launch')), 'Chromium launch is proven');
  // b) two packages missing → apt installs exactly those (from the cached .deb files), no index refresh needed
  r = run({ MISSING: 'libgbm1 fonts-liberation' });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  const apt = r.calls.filter(c => c.startsWith('apt-get '));
  assert.deepEqual(apt, ['apt-get install -y --no-install-recommends libgbm1 fonts-liberation'], 'only the missing ones: ' + apt.join(' | '));
  assert.match(r.stdout, /fast path/);
  // c) Chromium does not launch after the fast path → the old full install runs (accuracy over speed)
  r = run({ MISSING: '', LAUNCH_RC: '1' });
  assert.ok(r.calls.some(c => c.includes('npx playwright install --with-deps chromium')), 'falls back to the full install');
  assert.match(r.stdout, /full install/);
  // the .deb files land in the cached folder
  assert.ok(fs.existsSync(path.join(tmp, '.cache/ci-apt-archives/partial')), 'apt archive folder is created under ~/.cache');
  console.log('ci-chromium-cache: OK');
} finally { fs.rmSync(tmp, { recursive: true, force: true }); }
