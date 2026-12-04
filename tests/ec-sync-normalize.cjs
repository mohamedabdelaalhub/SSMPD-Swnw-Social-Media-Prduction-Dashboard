// «مصروفات ومطالبات» (help 424): the sheet → raw rows normalisation of supabase/functions/ec-sync/normalize.ts (fake data only).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');
const src = fs.readFileSync(path.join(__dirname, '../supabase/functions/ec-sync/normalize.ts'), 'utf8');
const js = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }).outputText;
const mod = { exports: {} }; new Function('module', 'exports', 'require', js)(mod, mod.exports, require);
const { normalize, num, day } = mod.exports;
const sample = JSON.parse(fs.readFileSync(path.join(__dirname, 'fixtures/ec-bridge-sample.json'), 'utf8'));

assert.equal(num('(1,234.50)'), -1234.5); assert.equal(num('٢٥'), 25); assert.equal(num('abc'), null);
assert.equal(day('19-09-2026'), '2026-09-19'); assert.equal(day('2026-08-20 0:00:00'), '2026-08-20');

const out = normalize(sample);
assert.deepEqual(out.tabs, ['tx', 'oe', 'claims', 'claim_lines']);
const mv = out.rows.filter(r => r.tab === 'tx' || r.tab === 'oe');
assert.equal(mv.length, 13, 'every movement row is kept');
assert.ok(mv.every(r => r.payload.amount > 0), 'amounts are positive with a kind');
assert.equal(new Set(out.rows.map(r => r.tab + r.row_key)).size, out.rows.length, 'row keys are unique');
// the two identical Google One lines (one has the card, one not yet) keep two distinct keys, and the card is NOT in the key
const g = mv.filter(r => r.payload.vendor === 'Google One');
assert.equal(g.length, 2); assert.notEqual(g[0].row_key, g[1].row_key);
assert.ok(!g[0].row_key.includes('3319'), 'card digits never in the key');
const again = normalize(JSON.parse(JSON.stringify(sample).replace('"cardLast4": "", "sourceRow": 3', '"cardLast4": "3319", "sourceRow": 3')));
assert.deepEqual(again.rows.map(r => r.row_key), out.rows.map(r => r.row_key), 'filling in the card later keeps every key');
// file balance = charges − payments (the 4650 charges cancel with their -C mirror)
const bal = mv.reduce((t, r) => t + (r.payload.kind === 'charge' ? r.payload.amount : -r.payload.amount), 0);
const signed = sample.transactions.concat(sample.otherExpensesItems).reduce((t, r) => t + r.amount, 0);
assert.equal(Math.round(bal * 100), Math.round(-signed * 100));
assert.equal(mv.find(r => r.payload.op_code === 'ZZZZ0001Q4-C').payload.kind, 'payment');
assert.equal(mv.find(r => r.payload.op_code === 'تحويل 1').payload.date, null, 'an undated payment keeps its month only');
assert.equal(mv.find(r => r.payload.op_code === 'CCCC3333').match_key, '2026-12-08|1200.50|CCCC3333');
const lines = out.rows.filter(r => r.tab === 'claim_lines');
assert.equal(lines.length, 5); assert.equal(lines[4].payload.visit_status, 'failed'); assert.equal(lines[0].row_key, 'clinido|900001|1');
assert.equal(out.rows.find(r => r.tab === 'claims').payload.amount, 1000);
// a missing «تفاصيل المطالبات» tab is not reported as read (the server keeps the old lines)
const noLines = normalize({ ...sample, claimTabsOk: ['claims'] });
assert.deepEqual(noLines.tabs, ['tx', 'oe', 'claims']);
if (process.env.EC_INGEST_OUT) fs.writeFileSync(process.env.EC_INGEST_OUT, JSON.stringify({ source: 'sheet', ok: true, tabs: out.tabs, rows: out.rows, closing: 3550.40, closing_month: '2026-11' }));
console.log('PASS ec-sync normalize (13 movements, 4650 mirror, stable keys, claim lines)');
// the edge function parses, checks roles server-side and never prints the bridge token
{ const f = 'supabase/functions/ec-sync/index.ts', c = fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
  const ast = ts.createSourceFile(f, c, ts.ScriptTarget.ES2022, true, ts.ScriptKind.TS);
  assert.equal(ast.parseDiagnostics.length, 0, f + ' parses');
  assert.match(c, /ALLOWED_ROLES = \["financial_manager", "super_admin"\]/); assert.match(c, /ec_sync_token_valid/);
  assert.ok(!/console\.log\([^)]*BRIDGE_TOKEN/.test(c), 'token never logged'); }
console.log('PASS ec-sync edge function parse + role list');
