// ci:fast
// The fast-lane rules (scripts/fast-lane.mjs, docs/FAST-LANE.md): only small UI fixes qualify; anything touching money,
// auth/roles, the data layer, migrations, server code, CI or adding a database write goes to the normal lane.
import assert from 'node:assert/strict';
import { classify, relatedTests, untestedJs, MAX_FILES } from '../scripts/fast-lane.mjs';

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
console.log('fast-lane-rules: OK');
