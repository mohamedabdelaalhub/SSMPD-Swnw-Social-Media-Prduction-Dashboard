// ci:fast
// 20270104505000 on PGlite (check I-F24): with housekeeping open, the bed board makes no bed ready before its cleaning was started and every step is marked; with it closed, as before.
const { way, boot, assert, ZM } = require('./helpers/hospital-check-fixes.cjs');
(async () => {
  await way('bed_ready_after_steps');
  const db = await boot('bed_ready_after_steps', { on: ['housekeeping'] }), D = '2026-12-28T'; await db.give(24, 'cleaner'); await db.me(1); await db.admin('setting', { key: 'deep_steps', value: ['خطوة تجريبية 1', 'خطوة تجريبية 2'] });
  const out = async n => { const s = await db.admit(n, n, D + `07:0${n}`), b = await db.val(`select bed_id from inpatient.stay_beds where stay_id = '${s}'`); await db.at(D + '08:00'); await db.q(`select inpatient.leave_bed('${s}', (select id from public.admins order by id limit 1))`); return db.val(`select id from inpatient.cleanings where bed_id = ${b} and ended_at is null`); };
  const names = (id, nursing, supervision) => db.me(1).then(() => db.rpc('inpatient_act', { p_branch: ZM, p_action: 'clean', p: { id, nursing, supervision } })), ended = id => db.val(`select ended_at is not null from inpatient.cleanings where id = '${id}'`), H = (a, p) => db.call(24, 'hospital_housekeeping_act', a, p);
  const c = await out(1); await assert.rejects(() => names(c, 'اسم تجريبي 1', 'اسم تجريبي 2'), /لم يبدأ تنظيف السرير/); await db.me(24); const job = (await db.q(`select id from hospital.clean_list('${ZM}') where cleaning_id = '${c}'`))[0].id; await H('start', { id: job }); await assert.rejects(() => names(c, 'اسم تجريبي 1', ''), /لم تكتمل خطوات التنظيف: خطوة تجريبية 1، خطوة تجريبية 2/);
  const now = async () => (await db.q(`select id from hospital.clean_list('${ZM}') where cleaning_id = '${c}'`))[0].id; await H('step', { id: await now(), step: 'خطوة تجريبية 1', ok: true }); await assert.rejects(() => names(c, 'اسم تجريبي 1', ''), /التنظيف: خطوة تجريبية 2/); await H('step', { id: await now(), step: 'خطوة تجريبية 2', ok: true }); await names(c, 'اسم تجريبي 1', ''); assert.equal(await ended(c), false); await names(c, '', 'اسم تجريبي 2'); assert.equal(await ended(c), true);
  await db.me(1); await db.admin('service', { service: 'housekeeping', on: false }); const e = await out(2); await names(e, 'اسم تجريبي 1', 'اسم تجريبي 2'); assert.equal(await ended(e), true);
  console.log('bed-ready-after-steps-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
