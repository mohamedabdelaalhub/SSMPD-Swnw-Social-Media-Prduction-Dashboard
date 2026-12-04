// ci:fast
// Fast lane safety net (owner 2026-12-04): when the full suite goes red on main after a merge, scripts/main-red.sh
// opens a `main-red` issue AND a ready (never auto-merged) revert PR. This runs the real script against a throw-away git
// repo with a fake `gh` that records every GitHub call, for the three cases: clean revert, revert that conflicts,
// and a second run for the same commit (no duplicate issue).
const fs = require('fs'), os = require('os'), path = require('path'), assert = require('assert');
const { execFileSync, spawnSync } = require('child_process');
const root = path.join(__dirname, '..');
const script = path.join(root, 'scripts/main-red.sh');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'main-red-'));
const sh = (cwd, ...a) => execFileSync('git', a, { cwd, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], env: { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@t', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@t' } }).trim();

// fake gh: logs "METHOD-ish args" and answers like the GitHub API (after --jq)
const bin = path.join(tmp, 'bin'); fs.mkdirSync(bin);
fs.writeFileSync(path.join(bin, 'gh'), `#!/usr/bin/env bash
{ printf '%s' "$*" | tr '\\n' ' '; echo; } >> "$GH_LOG"
case "$*" in
  *"issues?labels=main-red"*) [ -n "$GH_EXISTING" ] && echo "$GH_EXISTING"; exit 0;;
  *"/labels "*) exit 0;;
  *"/pulls "*) echo "https://github.com/o/r/pull/999";;
  *"/issues "*) echo 77;;
esac
`, { mode: 0o755 });

function setup(name) {
  const origin = path.join(tmp, name + '.git'); sh(tmp, 'init', '-q', '--bare', '-b', 'main', origin);
  const w = path.join(tmp, name); sh(tmp, 'clone', '-q', origin, w);
  sh(w, 'config', 'user.name', 't'); sh(w, 'config', 'user.email', 't@t');
  fs.writeFileSync(path.join(w, 'a.js'), 'one\n'); sh(w, 'add', '.'); sh(w, 'commit', '-qm', 'base');
  fs.writeFileSync(path.join(w, 'a.js'), 'one\ntwo\n'); sh(w, 'add', '.'); sh(w, 'commit', '-qm', 'Add two (#123)');
  const red = sh(w, 'rev-parse', 'HEAD');
  return { origin, w, red };
}
function run(w, red, extra = {}) {
  const log = path.join(tmp, 'gh-' + Math.random().toString(36).slice(2) + '.log'); fs.writeFileSync(log, '');
  const r = spawnSync('bash', [script], { cwd: w, encoding: 'utf8', env: { ...process.env, PATH: bin + ':' + process.env.PATH, GH_LOG: log, SHA: red, REPO: 'o/r', RUN_URL: 'https://run/1', TITLE: 't', ...extra } });
  return { ...r, calls: fs.readFileSync(log, 'utf8').trim().split('\n').filter(Boolean) };
}

try {
  // 1. clean revert → branch pushed with the revert on top of main, PR opened, issue labelled main-red links the PR
  {
    const { origin, w, red } = setup('clean');
    sh(w, 'push', '-q', 'origin', 'main');
    // something merged after the red commit (e.g. the version stamp) — the revert goes on top of the latest main
    fs.writeFileSync(path.join(w, 'b.txt'), 'later\n'); sh(w, 'add', '.'); sh(w, 'commit', '-qm', 'chore: stamp versions'); sh(w, 'push', '-q', 'origin', 'main');
    const r = run(w, red);
    assert.equal(r.status, 0, r.stdout + r.stderr);
    const br = 'revert-main-red-' + red.slice(0, 7);
    assert.equal(sh(origin, 'show', br + ':a.js'), 'one', 'the revert branch undoes exactly the red commit');
    assert.equal(sh(origin, 'show', br + ':b.txt'), 'later', 'and keeps what merged after it');
    assert.equal(sh(origin, 'rev-parse', br + '~1'), sh(origin, 'rev-parse', 'main'), 'one revert commit on top of the latest main');
    const pr = r.calls.find(c => c.includes('/pulls '));
    assert.ok(pr && pr.includes('head=' + br) && pr.includes('base=main') && pr.includes('#123'), 'ready revert PR for #123: ' + pr);
    assert.ok(pr.includes('اللي اتشال') && pr.includes('قاعدة 11'), 'revert PR says what it removes and that rule 11 needs an explicit order');
    assert.ok(!/merge/.test(r.calls.filter(c => !c.includes('-f body=')).join('\n')), 'the script never merges anything');
    const issue = r.calls.find(c => / repos\/o\/r\/issues -f title=/.test(c) || c.startsWith('api repos/o/r/issues -f'));
    assert.ok(issue && issue.includes('labels[]=main-red') && issue.includes(red.slice(0, 7)) && issue.includes('pull/999'), 'main-red issue links the revert PR: ' + issue);
    assert.ok(issue.includes('ممنوع أي دمج سريع'), 'the issue tells the queue to stop fast merges');
  }
  // 2. the red change was edited again after it merged → revert conflicts → no PR, issue says to revert by hand
  {
    const { w, red } = setup('conflict');
    fs.writeFileSync(path.join(w, 'a.js'), 'one\nTWO\n'); sh(w, 'add', '.'); sh(w, 'commit', '-qm', 'edit two'); sh(w, 'push', '-q', 'origin', 'main');
    const r = run(w, red);
    assert.equal(r.status, 0, r.stdout + r.stderr);
    assert.ok(!r.calls.some(c => c.includes('/pulls ')), 'no PR when the revert conflicts');
    const issue = r.calls.find(c => c.startsWith('api repos/o/r/issues -f'));
    assert.ok(issue && issue.includes('تعارض') && issue.includes('git revert ' + red.slice(0, 7)), 'issue explains the manual revert: ' + issue);
    assert.equal(sh(w, 'status', '--porcelain'), '', 'conflicted revert was aborted cleanly');
  }
  // 3. already reported (a re-run of the same red commit) → nothing new
  {
    const { w, red } = setup('again');
    sh(w, 'push', '-q', 'origin', 'main');
    const r = run(w, red, { GH_EXISTING: '55' });
    assert.equal(r.status, 0);
    assert.deepEqual(r.calls.filter(c => !c.includes('issues?labels=main-red')), [], 'no second issue or PR for the same commit');
  }
  const wf = fs.readFileSync(path.join(root, '.github/workflows/fast-lane.yml'), 'utf8');
  assert.ok(/notify-main-failure:[\s\S]*bash scripts\/main-red\.sh/.test(wf), 'fast-lane.yml runs scripts/main-red.sh when the full suite fails on main');
  assert.ok(/pull-requests: write/.test(wf) && /issues: write/.test(wf) && /contents: write/.test(wf), 'the job may push the branch, open the PR and the issue');
  console.log('main-red-revert: OK');
} finally { fs.rmSync(tmp, { recursive: true, force: true }); }
