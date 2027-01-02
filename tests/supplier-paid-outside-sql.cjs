// ci:fast
// 20270103303000 («سداد من خارج الخزينة») on top of 20270103302000 (one table of a supplier's charges and credits). PGlite with the REAL supplier migrations: both live dry-run files as
// written (each shows the fault before the change), the order of the files, twice refused, the exact rollbacks.  Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite'), { stand, PAGE } = require('./fixtures/pay-credit-choice-stand.cjs');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), MG = 'supabase/migrations/', between = (s, k) => s.split('-- >>> ' + k + ' >>>\n')[1].split('-- <<< ' + k + ' <<<')[0];
const FILES = [['20270103302000_supplier_one_list', 'supplier-one-list'], ['20270103303000_supplier_paid_outside', 'supplier-paid-outside']].map(([n, t]) => ({ n, M: R(MG + n + '.sql'), RB: R('supabase/rollbacks/' + n + '.rollback.sql'), L: R('tests/' + t + '-live-rollback.sql') }));
for (const { M, RB, L } of FILES) { assert.equal(between(L, 'body'), between(M, 'body'), 'live file body == migration body'); assert.equal(between(L, 'rollback'), between(RB, 'rollback'), 'live file rollback == rollback file'); assert.ok(/\nrollback;\s*$/.test(L) && !/^commit;/m.test(L)); }
const { MORE } = require('./fixtures/supplier-outside-shapes.cjs');
(async () => {
  const db = await stand(new PGlite()), q = async s => (await db.query(s)).rows; await db.exec(PAGE); await db.exec(MORE);
  await assert.rejects(db.exec(FILES[0].M), /أولًا/); await db.exec('rollback');
  for (const f of ['20261224400000_supplier_page', '20261224470000_pay_credit_choice', '20261224480000_supplier_page_credit_lines']) await db.exec(R(MG + f + '.sql'));
  const all = `select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance') order by 1`;
  const cons = `select conrelid::regclass::text t, conname, pg_get_constraintdef(oid) d from pg_constraint where conrelid::regclass::text ~ 'supplier|drawer' order by 1, 2`, state = async () => [await q(all), await q(cons)];
  await assert.rejects(db.exec(FILES[1].M), /أولًا 20270103302000/); await db.exec('rollback');
  const befores = [];
  for (const [i, { M, L }] of FILES.entries()) {
    const before = await state(); befores.push(before);
    const rows = (await db.exec(L)).find(x => x.fields.some(f => f.name === 'chk')).rows; for (const x of rows) assert.equal(x.ok, true, x.chk + ' — ' + x.detail); assert.equal(rows.length, [19, 29][i]);
    assert.deepEqual(await state(), before, 'nothing is kept');
    await db.exec(M); await assert.rejects(db.exec(M), /سبق تطبيق هذا الملف/); await db.exec('rollback');
  }
  await assert.rejects(db.exec(FILES[0].RB), /تراجع عن الأحدث أولًا/); await db.exec('rollback');
  for (const i of [1, 0]) { await db.exec(FILES[i].RB); assert.deepEqual(await state(), befores[i], 'rollback: byte for byte'); await assert.rejects(db.exec(FILES[i].RB), /غير مطبّق/); await db.exec('rollback'); }

  console.log('PASS supplier-paid-outside-sql: both live files, order, twice refused, exact rollbacks'); process.exit(0);
})().catch(e => { console.error(e.message || e, e.where || ""); process.exit(1); });
