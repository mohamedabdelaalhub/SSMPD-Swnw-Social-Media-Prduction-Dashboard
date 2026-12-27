// ci:fast
// 20261224480000 — «صفحة المورد» lists a maintenance invoice or a device on credit as an open invoice. PGlite with the REAL migrations (pay-credit-choice stand + 20261224470000 +
// 20261224400000): the live dry-run file as written, the guards, the exact rollback. Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite'), { stand, PAGE } = require('./fixtures/pay-credit-choice-stand.cjs');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), MG = 'supabase/migrations/', NAME = '20261224480000_supplier_page_credit_lines';
const M = R(MG + NAME + '.sql'), RB = R('supabase/rollbacks/' + NAME + '.rollback.sql'), L = R('tests/supplier-page-credit-lines-live-rollback.sql'), between = (s, k) => s.split('-- >>> ' + k + ' >>>\n')[1].split('-- <<< ' + k + ' <<<')[0];
assert.equal(between(L, 'body'), between(M, 'body'), 'live file body == migration body'); assert.equal(between(L, 'rollback'), between(RB, 'rollback'), 'live file rollback == rollback file'); assert.ok(/\nrollback;\s*$/.test(L) && !/^commit;/m.test(L));
(async () => {
  const db = await stand(new PGlite()), q = async s => (await db.query(s)).rows; await db.exec(PAGE); await db.exec(R(MG + '20261224400000_supplier_page.sql'));
  await assert.rejects(db.exec(M), /20261224470000 الأول/); await db.exec('rollback'); await db.exec(R(MG + '20261224470000_pay_credit_choice.sql'));
  const all = `select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance') order by 1`, before = await q(all);
  const rows = (await db.exec(L)).find(x => x.fields.some(f => f.name === 'chk')).rows; for (const x of rows) assert.equal(x.ok, true, x.chk + ' — ' + x.detail); assert.equal(rows.length, 10); assert.deepEqual(await q(all), before, 'nothing is kept');
  await db.exec(M); await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback'); await db.exec(RB); assert.deepEqual(await q(all), before, 'rollback: byte for byte'); await assert.rejects(db.exec(RB), /مش متطبق/); await db.exec('rollback');
  console.log('PASS supplier-page-credit-lines-sql: live file 9/9, order of the files, twice refused, exact rollback'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
