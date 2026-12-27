// ci:fast
// 20261224470000 — a maintenance invoice or a device bought on credit («مصروف أو أصل ثابت» ← «آجل على المورد») is paid from the drawer or by «طلب سداد مورد».
// PGlite: the REAL migrations of the supplier invoices, the asset choice, the opening balance, the withholding and the drawer request, run one after the other over
// the shared supplier fixture. It runs the live dry-run file as written (its rows 03-04 see the fault first), then the guards and the exact rollback. Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const { stand, U } = require('./fixtures/pay-credit-choice-stand.cjs');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), MG = 'supabase/migrations/', NAME = '20261224470000_pay_credit_choice';
const M = R(MG + NAME + '.sql'), RB = R('supabase/rollbacks/' + NAME + '.rollback.sql'), L = R('tests/pay-credit-choice-live-rollback.sql');
const between = (s, k) => s.split('-- >>> ' + k + ' >>>\n')[1].split('-- <<< ' + k + ' <<<')[0];
assert.equal(between(L, 'body'), between(M, 'body'), 'live file body == migration body'); assert.equal(between(L, 'rollback'), between(RB, 'rollback'), 'live file rollback == rollback file');
assert.ok(/\nrollback;\s*$/.test(L) && !/^commit;/m.test(L), 'the live file ends in rollback');
(async () => {
  const db = await stand(new PGlite()), q = async (s, a) => (await db.query(s, a || [])).rows;
  const all = `select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance') order by 1`;
  const cons = `select conrelid::regclass::text t, conname n, pg_get_constraintdef(oid) d from pg_constraint where conrelid::regclass::text ~ 'supplier_payment_invoices|supplier_wht_lines|drawer_request_invoices' order by 1, 2`;
  const before = await q(all), cBefore = await q(cons);
  const rows = (await db.exec(L)).find(x => x.fields.some(f => f.name === 'chk')).rows;
  if (process.env.SHOW) console.table(rows);
  for (const x of rows) assert.equal(x.ok, true, x.chk + ' — ' + x.detail); assert.equal(rows.length, 36);
  assert.equal((await q(`select to_regclass('clinic_finance.credit_choice_saved_defs') x`))[0].x, null, 'nothing is kept'); assert.deepEqual(await q(all), before);
  // ---------- applied: twice refused, exactly one target, rollback exact ----------
  await db.exec(M); await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  assert.equal((await q(`select relrowsecurity r from pg_class where oid = 'clinic_finance.credit_choice_saved_defs'::regclass`))[0].r, true);
  await db.exec(`insert into clinic_finance.asset_classifications(id, choice, funding, supplier_id, supplier_ref, name, cost, status, created_by, token, expense_account) values ('${U(700)}','expense','supplier','${U(10)}','T-1','صيانة',50,'approved','${U(1)}',gen_random_uuid(),'5123')`);
  await assert.rejects(q(`insert into clinic_finance.supplier_payment_invoices(event_id, receipt_id, choice_id, amount, created_by) select id, '${U(50)}', '${U(700)}', 10, '${U(1)}' from clinic_finance.supplier_events limit 1`), /check constraint/, 'one target only');
  await q(`insert into clinic_finance.supplier_payment_invoices(event_id, choice_id, amount, created_by) select id, '${U(700)}', 10, '${U(1)}' from clinic_finance.supplier_events limit 1`);
  assert.equal(+(await q(`select clinic_finance.supplier_credit_open('${U(700)}') v`))[0].v, 40);
  await assert.rejects(db.exec(RB), /الرجوع بقى مش ممكن/, 'refused while a payment names one'); await db.exec('rollback');
  await db.exec(`delete from clinic_finance.supplier_payment_invoices where choice_id is not null`);
  await db.exec(RB); assert.deepEqual(await q(all), before, 'rollback: every function and its rights'); assert.deepEqual(await q(cons), cBefore, 'and the checks'); await assert.rejects(db.exec(RB), /مش متطبق/); await db.exec('rollback');
  await db.exec(M); await db.exec((await q(`select replace(pg_get_functiondef('clinic_finance.supplier_open_lines(uuid)'::regprocedure), 'where q.open', 'where 0 + q.open') d`))[0].d);
  await assert.rejects(db.exec(RB), /اتغيرت بعد الملف ده/, 'a newer body stops the rollback'); await db.exec('rollback');
  console.log('PASS pay-credit-choice-sql: live file 35/35, twice refused, one target only, exact rollback, guards');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
