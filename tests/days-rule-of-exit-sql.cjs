// ci:fast
// 20270104485000 on PGlite (check I-F11): a change of the rules for counting days does not touch a patient who has left; who is still inside follows the rule of today.
const { way, boot, assert, id, ZM } = require('./helpers/hospital-check-fixes.cjs');
(async () => {
  await way('days_rule_of_exit');
  const db = await boot('days_rule_of_exit'), D = n => `2026-12-${n}T`; for (const n of [21, 22]) await db.call(1, 'case_file_setup_act', 'assign', { duty: 'patient_accounts', admin_id: id(n) }); const rule = (o = {}) => db.call(1, 'case_file_setup_act', 'rules', { day_start: '12:00', leave_hours: '24', short_stay: 'one', before_start: 'join', alert_percent: '80', ...o });
  const out = await db.admit(1, 1, D(20) + '13:00'), stays = await db.admit(2, 2, D(20) + '13:00'); await db.at(D(20) + '14:00'); await db.me(21); const files = (await db.board_()).files, acc = s => files.find(f => f.stay_id === s).id, A = acc(out), B = acc(stays); await db.call(21, 'case_file_act', 'companion', { account: A, name: 'مرافق تجريبي', bearer: 'patient', from: D(20) + '13:30' });
  await db.at(D(22) + '15:00'); await db.q(`update inpatient.stay_beds set ended_at = public.tnow() where stay_id = '${out}'`); await db.q(`update inpatient.stays set ended_at = public.tnow() where id = '${out}'`);
  const see = async a => { await db.me(21); const f = await db.one(a); return { days: f.day_list.map(d => d.counted), live: f.lines.filter(l => l.source === 'day' && !l.reversed && !l.reverses).length, comp: f.lines.filter(l => l.source === 'companion' && !l.reversed && !l.reverses).length, n: f.lines.length }; }, a1 = await see(A), b1 = await see(B); assert.deepEqual([a1.days, a1.live, a1.comp], [[true, true, true], 3, 3]);
  // the day after: the last day now needs 60 hours, and the day starts at 06:00
  await db.at(D(23) + '09:00'); await rule({ leave_hours: '60' }); assert.deepEqual(await see(A), a1, 'left: the rule of his day'); await rule({ leave_hours: '60', day_start: '06:00', before_start: 'own' }); assert.deepEqual(await see(A), a1); await db.at(D(23) + '10:00'); await rule({ leave_hours: '0', short_stay: 'none' }); assert.deepEqual(await see(A), a1, 'the first change after he left tells it, whatever comes next');
  // inside: the rule of today
  await rule({ leave_hours: '72' }); const b2 = await see(B); assert.equal(b2.days[b2.days.length - 1], false); assert.notDeepEqual(b2, b1);
  // who leaves now keeps the rule of now
  await db.q(`update inpatient.stay_beds set ended_at = public.tnow() where stay_id = '${stays}'`); await db.q(`update inpatient.stays set ended_at = public.tnow() where id = '${stays}'`); const b3 = await see(B); await db.at(D(24) + '10:00'); await rule(); assert.deepEqual(await see(B), b3);
  console.log('days-rule-of-exit-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
