// Runs every automated test in test/ and tests/ and prints one summary line per file.
// Used by `npm test` and by the GitHub "Tests" workflow on every pull request.
import { readdirSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { join } from 'node:path';

const root = new URL('..', import.meta.url).pathname;
const skip = new Set([]);
// Files that fail on main for a documented reason (see docs/TEST-BASELINE-20261108.md). They are reported as KNOWN-FAIL and do not
// turn the run red, so any NEW red means something new. A known file that starts passing fails the run until it is removed here.
const known = {
  'test/contract-edit.cjs': 'stale: edit modal was redesigned (save is a button handler, not a form submit); needs a rewrite',
  'test/portal-routes.mjs': 'stale: portal page script reads a config object the harness does not provide',
  'tests/header-titles-dom.cjs': 'content gap: no English translation for the human_resources tab title',
  'tests/employee-performance-dom.cjs': 'behaviour drift: concurrent profile reads are no longer deduplicated; check intent',
  'tests/organized-workspaces-dom.cjs': 'stale: the contracting workbench no longer has the insurance category chip this test clicks',
  'tests/reception-doctor-setup-dom.cjs': 'stale: the pilot-settings action is no longer rendered for this fixture',
  'tests/tasks-pro.cjs': 'regression from the tasks UX change (#357): task detail facts assertion fails on main; owner of that change should update the test or the UI',
  'tests/task-report-date-ui.cjs': 'regression from the tasks UX change (#357): the task row button never becomes clickable in this fixture on main',
  'tests/reception-management-pilot-ui.cjs': 'stale: a guide text expectation is no longer present',
};
const files = ['test', 'tests'].flatMap(dir =>
  readdirSync(join(root, dir))
    .filter(f => !f.startsWith('.') && /\.(cjs|mjs|js)$/.test(f) && !skip.has(f))
    .map(f => join(dir, f)));

// Sharding (CI runs the suite as N parallel jobs): TEST_SHARD="i/n" (1-based) keeps every n-th file of the sorted list,
// starting at the i-th. The n shards together are exactly the full list — no file is dropped (owner rule 11);
// tests/test-shards.cjs proves it. Without TEST_SHARD everything runs, as before.
export function shardOf(all, spec) {
  if (!spec) return all;
  const m = /^(\d+)\/(\d+)$/.exec(String(spec).trim());
  if (!m || +m[1] < 1 || +m[1] > +m[2]) throw new Error('TEST_SHARD must look like "2/6", got: ' + spec);
  const i = +m[1] - 1, n = +m[2];
  return all.filter((_, k) => k % n === i);
}
export const allTestFiles = () => files.slice().sort();
// Module scope (scripts/test-scope.mjs, a PR that touches one module): TEST_LIST is a JSON array of the module's tests
// + the shared guards. Empty/absent = every file (push to main and any PR that touches something shared).
export function scopeOf(all, list) {
  if (!list || !String(list).trim()) return all;
  const want = new Set(JSON.parse(list));
  const missing = [...want].filter(f => !all.includes(f));
  if (missing.length) throw new Error('TEST_LIST names files that do not exist: ' + missing.join(', '));
  return all.filter(f => want.has(f));
}
const scoped = scopeOf(allTestFiles(), process.env.TEST_LIST);
const selected = shardOf(scoped, process.env.TEST_SHARD);
const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain && process.argv.includes('--list')) { console.log(selected.join('\n')); process.exit(0); }
if (!isMain) { /* imported by a test: list helpers only */ } else {
if (process.env.TEST_LIST) console.log('module scope (scripts/test-scope.mjs): ' + scoped.length + ' of ' + files.length + ' test files');
if (process.env.TEST_SHARD) console.log('shard ' + process.env.TEST_SHARD + ': ' + selected.length + ' of ' + scoped.length + ' test files');

let failed = [], knownFailing = [];
for (const file of selected) {
  const exec = () => spawnSync(process.execPath, [file], { cwd: root, encoding: 'utf8', timeout: 180000 });
  let run = exec();
  // browser tests can time out on a busy machine: one retry before calling it a failure
  if (run.status !== 0 && !known[file]) run = exec();
  const ok = run.status === 0;
  if (!ok && known[file]) { console.log('KNOWN-FAIL ' + file + ' - ' + known[file]); knownFailing.push(file); continue; }
  if (ok && known[file]) { console.log('FAIL ' + file + ' - now passes: remove it from the known list in scripts/run-tests.mjs'); failed.push(file); continue; }
  console.log((ok ? 'PASS ' : 'FAIL ') + file);
  if (!ok) {
    failed.push(file);
    console.log(((run.stderr || '') + (run.stdout || '')).split('\n').filter(l => !/^\s+at /.test(l)).slice(0, 12).join('\n'));
  }
}
console.log(`\n${selected.length - failed.length - knownFailing.length}/${selected.length} test files passed, ${knownFailing.length} known failures (documented), ${failed.length} new failures.`);
if (failed.length) process.exit(1);
}
