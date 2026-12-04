// ci:fast
// «اختبارات الموديول بس» (owner 2026-12-04): a PR that touches one module (assets/js/<module>/) runs that module's tests
// + the shared guards; anything shared → the full suite; main always runs the full suite. scripts/test-scope.mjs decides,
// scripts/run-tests.mjs runs TEST_LIST. This keeps the rules strict (anything unsure → full) and the wiring in place.
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { decide, moduleTests, moduleKeys, SHARED_GUARDS } from '../scripts/test-scope.mjs';
import { scopeOf, shardOf, allTestFiles } from '../scripts/run-tests.mjs';

const files = { reception: ['reception-owed.js', 'arrival-collect.js'], finance: ['finance-cash.js'], hr: ['hr-shell.js'] };
const mf = k => files[k] || [];
const mod = (changed, idx = [], m) => { const v = decide(changed, idx, mf); assert.equal(v.scope, 'module', changed.join(', ') + ' → ' + v.reasons); if (m !== undefined) assert.equal(v.module, m); };
const full = (changed, idx = [], why) => { const v = decide(changed, idx, mf); assert.equal(v.scope, 'full', changed.join(', ') + ' must run the full suite'); if (why) assert.ok(v.reasons.some(r => r.includes(why)), v.reasons.join(' | ')); };

// one module (+ its CSS, help text, its index.html line, its tests, docs) → module only
mod(['assets/js/reception/reception-owed.js'], [], 'reception');
mod(['assets/js/reception/arrival-collect.js', 'assets/css/arrival-collect.css', 'assets/js/dashboard-help-data.js',
  'assets/js/dashboard-help-fields.js', 'docs/dashboard-help-fields.json', 'tests/collect-at-arrival-dom.cjs', 'docs/OWNER-DECISIONS.md',
  'tests/index-assets.txt', 'scripts/build-dashboard-help.py', 'index.html'],
  ['<script src="assets/js/reception/arrival-collect.js?v=1"></script>', '<link rel="stylesheet" href="assets/css/arrival-collect.css?v=1">'], 'reception');
mod(['tests/some-test-dom.cjs', 'docs/x.md'], [], '');   // only tests/docs → that test + the guards

// anything shared or risky → full
full(['assets/js/reception/reception-owed.js', 'assets/js/app.js'], [], 'assets/js/app.js');
full(['assets/js/dashboard-help.js'], [], 'dashboard-help.js');               // the help engine is shared code
full(['config.js']);
full(['supabase/migrations/20261205000000_x.sql'], [], 'supabase/');
full(['.github/workflows/tests.yml']);
full(['scripts/run-tests.mjs']);
full(['server/x.py']);
full(['package.json']);
full(['my-turn.html']);
full(['assets/img/logo.svg']);
full(['tests/helpers/fake-supabase.cjs'], [], 'helpers');                    // a helper is used by many tests
full(['assets/css/styles.css'], [], 'styles.css');                           // shared CSS
full(['assets/js/reception/reception-owed.js', 'assets/js/finance/finance-cash.js'], [], 'more than one module');
full(['assets/js/reception/reception-owed.js', 'index.html'], ['<script src="assets/js/finance/finance-cash.js?v=1"></script>'], 'index.html');
full(['assets/js/reception/reception-owed.js', 'index.html'], ['<script src="assets/js/app.js?v=1"></script>'], 'index.html');
full(['assets/js/notamodule/x.js']);

// the module's tests: names in any form, the changed tests, the guards, help guards when help text changed
const tests = ['tests/a-dom.cjs', 'tests/b-ui.cjs', 'tests/c.cjs', 'tests/d.cjs', 'tests/e.cjs', 'tests/f.cjs', ...SHARED_GUARDS, 'tests/dashboard-help-dom.cjs', 'tests/dashboard-help-fields-dom.cjs'];
const text = {
  'tests/a-dom.cjs': "load('assets/js/reception/reception-owed.js')",
  'tests/b-ui.cjs': "['reception/arrival-collect', 'x'].map(n => 'assets/js/' + n + '.js')",
  'tests/c.cjs': "page.addStyleTag({ path: 'assets/css/arrival-collect.css' })",
  'tests/d.cjs': "require('./helpers/reception-owed-sql-like-name-x.cjs')",   // longer name, not the module file
  'tests/e.cjs': 'nothing here',
  'tests/f.cjs': "load('assets/js/finance/finance-cash.js')",
};
const rd = t => text[t] || '';
const picked = moduleTests('reception', files.reception, tests, rd, ['tests/e.cjs']);
for (const t of ['tests/a-dom.cjs', 'tests/b-ui.cjs', 'tests/c.cjs', 'tests/e.cjs', ...SHARED_GUARDS]) assert.ok(picked.includes(t), 'must run ' + t);
for (const t of ['tests/d.cjs', 'tests/f.cjs', 'tests/dashboard-help-dom.cjs']) assert.ok(!picked.includes(t), 'must not run ' + t);
assert.ok(moduleTests('reception', files.reception, tests, rd, ['assets/js/dashboard-help-data.js']).includes('tests/dashboard-help-dom.cjs'), 'help text changed → help screen tests');

// the real repo: every module has tests, every guard exists, and the guards are in every module run
const all = allTestFiles();
for (const g of SHARED_GUARDS) assert.ok(all.includes(g), 'shared guard missing: ' + g);
for (const k of moduleKeys()) {
  const names = readdirSync(new URL('../assets/js/' + k, import.meta.url)).filter(f => f.endsWith('.js'));
  assert.ok(names.length, k + ' has its folder');
  const sel = moduleTests(k, names, all, t => readFileSync(new URL('../' + t, import.meta.url), 'utf8'), []);
  assert.ok(sel.length > SHARED_GUARDS.length, k + ': no module tests found');
}

// run-tests.mjs: TEST_LIST narrows, empty = everything, a wrong name fails loudly; shards still cover the list exactly
assert.deepEqual(scopeOf(all, ''), all);
const some = [all[3], all[1], all[7]];
assert.deepEqual(scopeOf(all, JSON.stringify(some)), [all[1], all[3], all[7]]);
assert.throws(() => scopeOf(all, JSON.stringify(['tests/no-such-test.cjs'])), /do not exist/);
const scoped = scopeOf(all, JSON.stringify(all.slice(0, 20)));
assert.deepEqual([1, 2, 3, 4, 5, 6].flatMap(i => shardOf(scoped, i + '/6')).sort(), scoped, 'module run is split over the 6 shards, nothing dropped');

// workflow wiring
const yml = readFileSync(new URL('../.github/workflows/tests.yml', import.meta.url), 'utf8');
assert.match(yml, /node scripts\/test-scope\.mjs --base "origin\/\$\{\{ github\.base_ref \}\}"/, 'PRs are scoped against their base');
assert.match(yml, /node scripts\/test-scope\.mjs --full/, 'push to main always runs the full suite');
assert.match(yml, /TEST_LIST: \$\{\{ needs\.scope\.outputs\.tests \}\}/, 'shards run the scope list');
assert.match(yml, /tests-shard:[\s\S]*needs: scope/, 'shards wait for the scope');
console.log('test-scope: OK');
