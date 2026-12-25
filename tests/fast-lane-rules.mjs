// ci:fast
// The fast-lane rules (scripts/fast-lane.mjs, docs/FAST-LANE.md): only small UI fixes qualify; anything touching money,
// auth/roles, the data layer, migrations, server code, CI or adding a database write goes to the normal lane.
import assert from 'node:assert/strict';
import { classify, relatedTests, laneTests, untestedJs, MAX_FILES, MAX_TEST_SECONDS, estimateSeconds } from '../scripts/fast-lane.mjs';
import { readFileSync, readdirSync } from 'node:fs';

const yes = (files, added = []) => assert.equal(classify(files, added).fast, true, files.join(', ') + ' should be fast: ' + classify(files, added).reasons);
const no = (files, added = [], why) => { const v = classify(files, added); assert.equal(v.fast, false, files.join(', ') + ' must NOT be fast'); if (why) assert.ok(v.reasons.some(r => r.includes(why)), v.reasons.join(' | ')); };

yes(['assets/css/approvals-banner.css']);
yes(['assets/js/approvals-banner.js', 'assets/css/approvals-banner.css', 'assets/js/dashboard-help-data.js', 'tests/approvals-banner-dom.cjs']);
yes(['index.html', 'assets/js/home-welcome-redesign.js', 'docs/OWNER-DECISIONS.md']);
yes(['assets/js/today/today-operations.js'], [{ file: 'assets/js/today/today-operations.js', line: "const rows = await db.from('visits').select('*');" }]);

no(['supabase/migrations/20261204000000_x.sql'], [], 'path not allowed');
no(['assets/js/finance/finance-cash.js'], [], 'money');
no(['assets/js/reception-collect.js'], [], 'money');
no(['assets/js/auth.js'], [], 'money / auth');
no(['assets/js/roles.js']);
no(['assets/js/db.js']);
no(['config.js'], [], 'path not allowed');
no(['.github/workflows/tests.yml'], [], 'path not allowed');
no(['scripts/run-tests.mjs'], [], 'path not allowed');
no(['server/patient_file_name_check/app.py']);
no(['patient-portal/app.js']);
no(['assets/js/today/today-operations.js'], [{ file: 'assets/js/today/today-operations.js', line: "await db.rpc('close_shift', {})" }], 'database write');
no(['assets/js/today/today-operations.js'], [{ file: 'assets/js/today/today-operations.js', line: "sb.from('x').update({a:1})" }], 'database write');
no([], [], 'no changed files');
no(Array.from({ length: MAX_FILES + 1 }, (_, i) => `assets/css/f${i}.css`), [], 'changed files');

const tests = ['tests/a-dom.cjs', 'tests/b-dom.cjs', 'tests/c.cjs', 'tests/index-assets-guard.cjs'];
const text = { 'tests/a-dom.cjs': "load('assets/js/approvals-banner.js')", 'tests/b-dom.cjs': 'nothing', 'tests/c.cjs': '// ci:fast\nx', 'tests/index-assets-guard.cjs': 'guard' };
assert.deepEqual(relatedTests(['assets/js/approvals-banner.js'], tests, f => text[f]), ['tests/a-dom.cjs', 'tests/c.cjs']);
assert.deepEqual(relatedTests(['index.html', 'tests/b-dom.cjs'], tests, f => text[f]), ['tests/b-dom.cjs', 'tests/c.cjs', 'tests/index-assets-guard.cjs']);
// Accuracy: a changed screen JS file needs a test changed/added in the same PR that names it.
const src = { 'tests/approvals-banner-dom.cjs': "load('assets/js/approvals-banner.js')", 'tests/other.cjs': 'x' };
const rd = f => src[f];
assert.deepEqual(untestedJs(['assets/js/approvals-banner.js', 'tests/approvals-banner-dom.cjs'], rd), []);
assert.deepEqual(untestedJs(['assets/js/approvals-banner.js'], rd), ['assets/js/approvals-banner.js']);
assert.deepEqual(untestedJs(['assets/js/approvals-banner.js', 'tests/other.cjs'], rd), ['assets/js/approvals-banner.js']);
assert.deepEqual(untestedJs(['assets/js/dashboard-help-data.js', 'assets/css/x.css'], rd), [], 'help text and CSS do not need a new test');
// Size by expected time, not by count (2026-12-07): every related test still runs; only the cap changed.
const pw = "require('./helpers/page-playwright.cjs')", dom = "require('jsdom')";
assert.equal(estimateSeconds([pw, pw, dom, dom]), (6 + 6 + 1 + 1) / 4);
assert.ok(estimateSeconds(Array(56).fill(dom)) <= MAX_TEST_SECONDS, 'many quick jsdom tests stay in the fast lane');
assert.ok(estimateSeconds(Array(100).fill(pw)) > MAX_TEST_SECONDS, 'a change that needs 100 browser tests is too broad');
// the real case that started this: reception-workspace.js (one file, many quick tests) fits
const all = ['test', 'tests'].flatMap(d => readdirSync(new URL('../' + d, import.meta.url)).filter(f => /\.(cjs|mjs|js)$/.test(f)).map(f => d + '/' + f));
const rd2 = f => readFileSync(new URL('../' + f, import.meta.url), 'utf8');
const rw = relatedTests(['assets/js/reception/reception-workspace.js'], all, rd2).map(rd2).filter(t => t.split('\n', 1)[0].trim() !== '// ci:fast');
assert.ok(rw.length > 40, 'reception-workspace.js has more than 40 related tests (' + rw.length + ')');
assert.ok(estimateSeconds(rw) <= MAX_TEST_SECONDS, 'reception-workspace.js related tests fit the fast lane: ' + estimateSeconds(rw) + 's');
// the lane does not repeat the ci:fast files: feature-syntax runs them, and the gate needs it green for a fast PR too
assert.deepEqual(laneTests(['tests/a-dom.cjs', 'tests/c.cjs'], f => text[f]), ['tests/a-dom.cjs']);
{
  const { decide } = await import('../scripts/merge-gate.mjs');
  const ok = (name, i) => ({ id: i, name, status: 'completed', conclusion: 'success' }), base = { headSha: '1234567aaaa', labels: ['automerge-1234567'], files: ['assets/css/x.css'], mainRedOpen: false };
  assert.notEqual(decide({ ...base, checks: [ok('fast-lane-tests', 1)] }).state, 'success', 'fast lane alone is never enough');
  assert.equal(decide({ ...base, checks: [ok('fast-lane-tests', 1), ok('feature-syntax', 2)] }).state, 'success');
}
console.log('fast-lane-rules: OK');
