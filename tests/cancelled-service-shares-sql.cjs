// ci:fast
// 20261227145000: a cancelled service leaves 0 for the performer, the referrer, the nurses, the platform and the employee's salary. PGlite with the REAL bodies (tests/fixtures/order-shares-stand.cjs):
// the whole live dry-run file as written (it shows the fault first), the uncollected cancellation, twice refused, the exact rollback, the read-only count of old records. Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite'), { stand } = require('./fixtures/order-shares-stand.cjs');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), N = '20261227145000_cancelled_service_shares', between = (s, k) => s.split('-- >>> ' + k + ' >>>\n')[1].split('-- <<< ' + k + ' <<<')[0];
const M = R('supabase/migrations/' + N + '.sql'), RB = R('supabase/rollbacks/' + N + '.rollback.sql'), L = R('tests/cancelled-service-shares-live-rollback.sql'), COUNT = R('supabase/ops/20261227_cancelled_shares_count.sql');
assert.equal(between(L, 'body'), between(M, 'body'), 'live file body == migration body'); assert.equal(between(L, 'rollback'), between(RB, 'rollback'), 'live file rollback == rollback file'); assert.ok(/\nrollback;\s*$/.test(L) && !/^commit;/m.test(L));
const L2 = R('tests/cancelled-service-shares-roles-live-rollback.sql'); assert.equal(between(L2, 'body'), between(M, 'body'), 'the roles file carries the same body'); assert.ok(/\nrollback;\s*$/.test(L2) && !/^commit;/m.test(L2));
assert.ok(!/\b(insert|update|delete|alter|drop|create)\b/i.test(COUNT.replace(/--.*$/gm, '')), 'the count only reads');
(async () => {
  const db = await stand(new PGlite()), q = async s => (await db.query(s)).rows;
  const defs = () => q(`select p.oid::regprocedure::text f, pg_get_functiondef(p.oid) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance', 'clinic_reception') order by 1`);
  const before = await defs(), rows = (await db.exec(L)).find(x => x.fields.some(f => f.name === 'chk')).rows;
  for (const x of rows) assert.equal(x.ok, true, x.chk + ' — ' + x.detail); assert.equal(rows.length, 19); assert.deepEqual(await defs(), before, 'nothing is kept');

  // an old record made by the old code, for the count; then the same order through the new code
  const setup = L.slice(L.indexOf('create function pg_temp.fh'), L.indexOf('-- ---------- the code that is there today')).replace(/ on commit drop/g, '');
  await db.exec(setup); await db.exec(`select pg_temp.svc('old', 1, 400)`); assert.equal((await q(`select pg_temp.cancel('old') m`))[0].m, null);
  const counted = await q(COUNT); assert.deepEqual(counted.map(x => [x.party, Number(x.orders), Number(x.amount)]), [['referrer', 1, 40]]);
  await db.exec(M); await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  // «إلغاء» at the desk of a service nobody paid for: the other door, the same result
  await db.exec(`select pg_temp.svc('n', 2, 0); select pg_temp.be('maker'); insert into clinic_reception.cancel_refunds(workspace_id, visit_id, order_ids, amount, status) select workspace_id, visit_id, array[id], 0, 'new' from clinic_reception.orders where id = pg_temp.w('n.o');
    select clinic_reception.void_direct_apply((select id from clinic_reception.cancel_refunds), pg_temp.w('maker'), null, 'تجربة');`);
  const n = (await q(`select pg_temp.has('n','doc') d, pg_temp.has('n','ref') r, pg_temp.has('n','nurse') h, pg_temp.has('n','unit') u, (select status from clinic_reception.orders where id = pg_temp.w('n.o')) s, (select count(*)::int from clinic_reception.journal where source = 'service_void_doctor' and source_id = (select request_id from clinic_reception.cancel_refunds)) j`))[0];
  assert.deepEqual([n.d, n.r, n.h, n.u].map(Number), [0, 0, 0, 0]); assert.equal(n.s, 'cancelled'); assert.equal(n.j, 1, 'the fee line keeps its name and its request');
  assert.equal((await q(COUNT)).length, 1, 'the old record is counted, not corrected');
  await db.exec(RB); assert.deepEqual(await defs(), before, 'rollback: byte for byte'); await assert.rejects(db.exec(RB), /مش متطبق/);
  console.log('PASS cancelled-service-shares-sql: the live file, both doors, twice refused, the count, the exact rollback'); process.exit(0);
})().catch(e => { console.error(e.message || e, e.where || ''); process.exit(1); });
