// ci:fast
// 20261230315000 on PGlite: only approved results are reports; the hand-over remembers the version and cannot be changed; a corrected report says the old version was handed over.
const assert = require('node:assert/strict');
const { boot, scene, common, outside, PARTS, ZM } = require('./helpers/lab-rad-db.cjs');
(async () => {
  const db = await boot({ parts: 2 }), before = await outside(db); await db.up(2); await assert.rejects(() => db.up(2), /من قبل/); await db.exec('rollback'); await db.down(2); await db.up(2); assert.equal(await outside(db), before);
  await scene(db); assert.equal((await common(db, assert)).doors, 12); await db.as('manager'); const v0 = await db.rpc('lab_rad_ranges', { p_branch: ZM, p_action: 'analyte', p: { test_id: db.test['F-002'], name: 'مؤشر تجريبي 1', kind: 'number' } }), A = v0.analytes[0].id;
  const act = (a, p) => db.rpc('lab_rad_result_act', { p_branch: ZM, p_action: a, p }), give = p => db.rpc('lab_rad_report_act', { p_branch: ZM, p_action: 'give', p }), list = q => db.rpc('lab_rad_reports', { p_branch: ZM, p_q: q || '' });
  const enter = (i, x, reason) => act('enter', { id: i, by_hand: true, reason, values: [{ analyte_id: A, value: x }] }).then(v => v.orders.find(o => o.id === i).result.id);
  const one = await db.received(1, 'F-002'), two = await db.received(2, 'F-002'); let r = await enter(one, '5'); await enter(two, '6'); assert.deepEqual((await list()).orders, [], 'entered is not a report'); await assert.rejects(() => give({ id: one, version: 1, given_to: 'patient', name: 'مريض تجريبي 1' }), /قيد التصحيح|غير معتمد/);
  await db.as('manager'); await act('approve', { result_id: r }); let v = await list(); assert.deepEqual([v.orders.length, v.today, v.orders[0].deliveries, v.orders[0].fixing], [1, 1, [], false]); assert.equal((await list('ZM-P-0002')).orders.length, 0); assert.equal((await list('zm-p-0001')).orders.length, 1);
  await db.as('tech1'); for (const [p, m] of [[{ given_to: '' }, /المستلم/], [{ name: '' }, /اسم المستلم/], [{ version: 2 }, /نسخة أحدث/], [{ id: two }, /قيد التصحيح|غير معتمد/]]) await assert.rejects(() => give({ id: one, version: 1, given_to: 'patient', name: 'مريض تجريبي 1', ...p }), m);
  v = await give({ id: one, version: 1, given_to: 'patient', name: 'مريض تجريبي 1' }); assert.deepEqual(v.orders[0].deliveries.map(d => [d.version, d.name, d.by]), [[1, 'مريض تجريبي 1', 'فني تجريبي 1']]); await assert.rejects(() => db.query(`update lab_rad.deliveries set name = 'آخر'`), /لا يُعدَّل/); await assert.rejects(() => db.query(`delete from lab_rad.deliveries`), /لا يُحذف/);
  // the correction: held while it is open, then the new version is not handed over yet
  r = await enter(one, '7', 'خطأ في النقل'); v = await list(); assert.deepEqual([v.orders[0].fixing, v.orders[0].approved[0].version], [true, 1]); await assert.rejects(() => give({ id: one, version: 1, given_to: 'patient', name: 'مريض تجريبي 1' }), /قيد التصحيح/);
  await db.as('manager'); await act('approve', { result_id: r }); v = await list(); assert.deepEqual([v.orders[0].approved.map(x => x.version), v.orders[0].deliveries[0].version], [[2, 1], 1]);
  await db.as('officer'); assert.equal((await list()).orders.length, 1); await assert.rejects(() => give({ id: one, version: 2, given_to: 'patient', name: 'مريض' }), e => e.code === '42501');
  await db.down(2); assert.equal((await db.q(`select to_regclass('lab_rad.deliveries') t`))[0].t, null); console.log('lab-rad-reports-sql: ok'); process.exit(0);
})().catch(e => { console.error(e.message, (e.stack || '').split('\n').filter(l => /tests/.test(l)).slice(0, 4).join('\n')); process.exit(1); });
