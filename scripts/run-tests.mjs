// Runs every automated test in test/ and tests/ (N at a time, TEST_JOBS=1 = one by one) and prints one line per file.
// Used by `npm test` and by the GitHub "Tests" workflow on every pull request.
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { runParallel, jobCount, weightOf } from './run-parallel.mjs';
import { fastTests } from './fast-list.mjs';
export { weightOf };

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

// Sharding (CI runs the suite as N parallel jobs): TEST_SHARD="i/n" (1-based). The files are spread by their expected
// time, not by count (2026-12-07: by count, one shard took 720s while another took 500s): heaviest first, each to the
// shard with the least time so far (ties → the lower shard). The weight comes from the file itself (weightOf), so there
// is no shared timings file to conflict on. The n shards together are exactly the full list — no file is dropped (owner
// rule 11); tests/test-shards.mjs proves it. Without TEST_SHARD everything runs, as before.
// weightOf (scripts/run-parallel.mjs) gives each file's expected seconds from what it loads.
const fileWeight = f => { try { return weightOf(readFileSync(join(root, f), 'utf8')); } catch { return 2; } };
export function shardOf(all, spec, weight = fileWeight) {
  if (!spec) return all;
  const m = /^(\d+)\/(\d+)$/.exec(String(spec).trim());
  if (!m || +m[1] < 1 || +m[1] > +m[2]) throw new Error('TEST_SHARD must look like "2/6", got: ' + spec);
  const i = +m[1] - 1, n = +m[2];
  const w = new Map(all.map(f => [f, weight(f)]));
  const order = all.slice().sort((a, b) => w.get(b) - w.get(a) || (a < b ? -1 : a > b ? 1 : 0));
  const load = Array(n).fill(0), mine = new Set();
  for (const f of order) {
    let k = 0;
    for (let j = 1; j < n; j++) if (load[j] < load[k]) k = j;
    load[k] += w.get(f);
    if (k === i) mine.add(f);
  }
  return all.filter(f => mine.has(f));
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
// TEST_EXCLUDE_FAST=1 (the CI shards, 2026-12-15, main chat 9): leave out the "// ci:fast" files — the 4 "feature-syntax"
// parts run every one of them on every run (PR and main), so each test file runs exactly once across the two jobs
// (tests/test-shards.mjs proves it). Locally (`npm test`, no env) everything runs, as before.
export const withoutFast = (list, on = process.env.TEST_EXCLUDE_FAST === '1') => { if (!on) return list; const f = new Set(fastTests()); return list.filter(x => !f.has(x)); };
const scoped = scopeOf(allTestFiles(), process.env.TEST_LIST);
const selected = shardOf(withoutFast(scoped), process.env.TEST_SHARD);
const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain && process.argv.includes('--list')) { console.log(selected.join('\n')); process.exit(0); }
if (!isMain) { /* imported by a test: list helpers only */ } else {
if (process.env.TEST_LIST) console.log('module scope (scripts/test-scope.mjs): ' + scoped.length + ' of ' + files.length + ' test files');
if (process.env.TEST_EXCLUDE_FAST === '1') console.log('fast tests left out (the feature-syntax parts run them): ' + (scoped.length - withoutFast(scoped).length));
if (process.env.TEST_SHARD) console.log('shard ' + process.env.TEST_SHARD + ': ' + selected.length + ' of ' + withoutFast(scoped).length + ' test files');

// N files at a time (scripts/run-parallel.mjs; TEST_JOBS, else the CPU count — 4 on GitHub's runner; TEST_JOBS=1 = one by
// one, as before 2026-12-07). Same checks as the old loop: every file runs, one retry for a failing file (browser tests
// can time out on a busy machine), known failures are still run and reported, and a known file that passes fails the run.
// Heaviest files start first so a long one does not start last.
const w = new Map(selected.map(f => [f, fileWeight(f)]));
const queue = selected.slice().sort((a, b) => w.get(b) - w.get(a) || (a < b ? -1 : 1));
console.log('running ' + jobCount() + ' at a time');
const { failed, known: knownFailing } = await runParallel(queue, { cwd: root, retry: true, known, runKnown: true });
console.log(`\n${selected.length - failed.length - knownFailing.length}/${selected.length} test files passed, ${knownFailing.length} known failures (documented), ${failed.length} new failures.`);
if (failed.length) process.exit(1);
}
