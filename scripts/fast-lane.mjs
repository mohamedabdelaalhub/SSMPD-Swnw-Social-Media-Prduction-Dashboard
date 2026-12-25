// «المسار السريع» (owner 2026-12-04: «عايز لما الموظف يقول على مشكلة، 10 دقايق ويكون التعديل اتعمل»).
// Decides AUTOMATICALLY whether a PR is a small, low-risk UI fix, and picks only the tests related to the files it changes.
//
//   node scripts/fast-lane.mjs --base <git-ref> [--run]     (CI: .github/workflows/fast-lane.yml)
//
// A PR is "fast" only when ALL of these hold (see docs/FAST-LANE.md):
//   1. every changed path is under ALLOWED (screen code, styles, images, the main page, tests, docs);
//   2. no changed path matches DENIED_NAME (money, auth/roles/permissions, database layer, config);
//   3. no ADDED line in a changed assets/js file calls the database to write or a server function
//      (.rpc( .insert( .update( .upsert( .delete( ) — reading screens stay fast, new writes do not;
//   4. at most MAX_FILES changed files, and its related tests (every one of them runs) fit in MAX_TEST_SECONDS at 4 at
//      a time, estimated per file by weightOf (2026-12-07: was «at most 40 related tests», which sent a one-line fix in
//      reception-workspace.js — 56 related tests, ~35s of work — to the full suite; the tests run are the same);
//   5. accuracy first (owner: «الدقة أهم شيء في شغلنا»): every changed screen JS file (help text files excepted) is
//      covered by a test file ADDED or CHANGED in the same PR that names it — speed comes from less waiting, never
//      from less checking. Rules 9-12 of CLAUDE.md still apply in full (docs/FAST-LANE.md).
// Anything else → normal lane (full suite before merge). The verdict and every reason are printed.
import { execFileSync } from 'node:child_process';
import { runParallel, weightOf } from './run-parallel.mjs';
import { readdirSync, readFileSync, appendFileSync } from 'node:fs';
import { join, basename } from 'node:path';

const root = new URL('..', import.meta.url).pathname;
export const ALLOWED = [
  /^assets\/js\/(?:[a-z][a-z0-9-]*\/)?[A-Za-z0-9._-]+\.js$/,
  /^assets\/css\/[A-Za-z0-9._-]+\.css$/,
  /^assets\/img\/[A-Za-z0-9._\/-]+$/,
  /^assets\/help\/(articles|fields)\/[A-Za-z0-9._-]+\.json$/,   // help sources (one file per article / field entry)
  /^assets\/index\/[A-Za-z0-9._-]+\.json$/,                    // index.html sources (one file per script / stylesheet)
  /^index\.html$/,
  /^tests?\/[A-Za-z0-9._\/-]+$/,
  /^docs\/.+/,
];
// File names that touch money, identity/permissions, the data layer or settings never go fast.
export const DENIED_NAME = /(^|\/)(auth|roles|db|config|supabase|app)\.js$|finance|treasury|payroll|cash|ledger|accounting|invoice|payment|refund|salary|wallet|money|billing|collect|drawer|custody|advance|debt|credit|price|permission|grant|access|security|patient-portal|portal-auth/i;
export const WRITE_CALL = /\.(rpc|insert|update|upsert|delete)\s*\(/;
export const MAX_FILES = 15;
// The related tests (not counting "// ci:fast" ones, which always run) must fit in this many seconds at FAST_JOBS at a time.
export const MAX_TEST_SECONDS = 120;
export const FAST_JOBS = 4;   // GitHub's ubuntu-24.04 runner
export const estimateSeconds = texts => texts.reduce((s, t) => s + weightOf(t), 0) / FAST_JOBS;

export function classify(files, addedJsLines) {
  const reasons = [];
  if (!files.length) reasons.push('no changed files');
  if (files.length > MAX_FILES) reasons.push(`${files.length} changed files (max ${MAX_FILES})`);
  for (const f of files) {
    if (!ALLOWED.some(r => r.test(f))) reasons.push('path not allowed in the fast lane: ' + f);
    else if (DENIED_NAME.test(f) && !/^(tests?|docs)\//.test(f)) reasons.push('money / auth / data-layer / config file: ' + f);
  }
  for (const { file, line } of addedJsLines) if (WRITE_CALL.test(line)) reasons.push(`database write or server function call added in ${file}: ${line.trim().slice(0, 120)}`);
  return { fast: reasons.length === 0, reasons };
}

// Condition 5: each changed screen JS file must be named by a test file changed/added in this PR.
export const HELP_TEXT = /^assets\/js\/dashboard-help(-data|-fields)?\.js$/;
export function untestedJs(files, read) {
  const changedTests = files.filter(f => /^tests?\/[^/]+\.(cjs|mjs|js)$/.test(f));
  const texts = changedTests.map(t => { try { return read(t); } catch { return ''; } });
  return files.filter(f => /^assets\/js\/(?:[a-z][a-z0-9-]*\/)?[^/]+\.js$/.test(f) && !HELP_TEXT.test(f))
    .filter(f => !texts.some(t => t.includes(basename(f))));
}

// Tests that mention a changed screen file by name (e.g. "today-operations.js" or "today-operations.css"),
// the changed tests themselves, and every "// ci:fast" test.
export function relatedTests(files, testFiles, read) {
  const stems = files.filter(f => /^assets\/(js|css)\//.test(f)).map(f => basename(f));
  const picked = new Set(files.filter(f => /^tests?\/[^/]+\.(cjs|mjs|js)$/.test(f) && testFiles.includes(f)));
  for (const t of testFiles) {
    const text = read(t);
    if (text.split('\n', 1)[0].trim() === '// ci:fast') picked.add(t);
    else if (stems.some(s => text.includes(s))) picked.add(t);
  }
  if (files.some(f => f === 'index.html' || f.startsWith('assets/index/'))) for (const t of testFiles) if (/index-assets|index-version|smoke/.test(t)) picked.add(t);
  if (files.some(f => f.startsWith('assets/help/'))) for (const t of testFiles) if (/dashboard-help|help-article|help-articles-files/.test(t)) picked.add(t);
  return [...picked].sort();
}

// What the fast lane runs itself: the related tests WITHOUT the "// ci:fast" ones. Those run in "feature-syntax" on the same
// head, and a fast PR is ready only when that check is green too (scripts/merge-gate.mjs rule 3), so no test is skipped.
export const laneTests = (tests, read) => tests.filter(t => read(t).split('\n', 1)[0].trim() !== '// ci:fast');

function git(args) { return execFileSync('git', args, { cwd: root, encoding: 'utf8' }); }
function listTests() {
  return ['test', 'tests'].flatMap(d => readdirSync(join(root, d)).filter(f => !f.startsWith('.') && /\.(cjs|mjs|js)$/.test(f)).map(f => d + '/' + f)).sort();
}

const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain) {
  const i = process.argv.indexOf('--base');
  if (i < 0 || !process.argv[i + 1]) { console.error('usage: node scripts/fast-lane.mjs --base <git-ref> [--run]'); process.exit(2); }
  const range = process.argv[i + 1] + '...HEAD';
  const files = git(['diff', '--name-only', range]).split('\n').filter(Boolean);
  const added = [];
  let cur = null;
  for (const l of git(['diff', '-U0', range, '--', 'assets/js']).split('\n')) {
    if (l.startsWith('+++ ')) cur = l.slice(6);
    else if (l.startsWith('+') && !l.startsWith('+++') && cur) added.push({ file: cur, line: l.slice(1) });
  }
  const verdict = classify(files, added);
  for (const f of untestedJs(files, t => readFileSync(join(root, t), 'utf8')))
    { verdict.fast = false; verdict.reasons.push('no test added or changed in this PR covers ' + f + ' (a fast PR must add/update a test that names it)'); }
  const tests = relatedTests(files, listTests(), f => readFileSync(join(root, f), 'utf8'));
  const run = laneTests(tests, t => readFileSync(join(root, t), 'utf8'));
  const related = run.map(t => readFileSync(join(root, t), 'utf8'));
  const est = estimateSeconds(related);
  console.log(`Related tests (not ci:fast): ${related.length}, about ${Math.round(est)}s at ${FAST_JOBS} at a time (max ${MAX_TEST_SECONDS}s)`);
  if (est > MAX_TEST_SECONDS) {
    verdict.fast = false; verdict.reasons.push(`related tests need about ${Math.round(est)}s (max ${MAX_TEST_SECONDS}s at ${FAST_JOBS} at a time): the change is too broad for the fast lane`);
  }
  console.log('Changed files (' + files.length + '):\n  ' + files.join('\n  '));
  console.log('\nFAST LANE: ' + (verdict.fast ? 'YES' : 'NO'));
  for (const r of verdict.reasons) console.log('  - ' + r);
  const needsBrowser = run.some(t => /playwright/.test(readFileSync(join(root, t), 'utf8')));
  if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, `fast=${verdict.fast}\nbrowser=${needsBrowser}\n`);
  if (process.argv.includes('--run')) {
    console.log('\nRelated tests (' + run.length + '; the "// ci:fast" files run in feature-syntax):');
    // Files that already fail on main for a documented reason (scripts/run-tests.mjs `known`) are reported, not counted.
    const known = Object.fromEntries([...readFileSync(join(root, 'scripts/run-tests.mjs'), 'utf8').matchAll(/^\s*'(tests?\/[^']+)':/gm)].map(m => [m[1], 'known']));
    // N at a time (scripts/run-parallel.mjs), one retry per failing file as before.
    const { failed } = await runParallel(run, { cwd: root, known, retry: true });
    console.log(`\nfast-lane tests: ${run.length - failed.length}/${run.length} passed`);
    if (failed.length) process.exit(1);
  }
}
