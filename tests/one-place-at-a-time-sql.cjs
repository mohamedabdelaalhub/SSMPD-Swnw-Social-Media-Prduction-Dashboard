// ci:fast
// 20270104495000 on PGlite (check I-F17, I-F21): the same surgeon or anaesthetist in two rooms at one hour is named in the log, and asked for a written reason where the hospital chose it; the same patient is not booked on two beds at one time.
const { way, boot, assert, ZM, patient } = require('./helpers/hospital-check-fixes.cjs');
(async () => {
  await way('one_place_at_a_time');
  const db = await boot('one_place_at_a_time', { on: ['operations'] }), T = await db.theatre(), D = '2026-12-28T'; await db.q(`insert into inpatient.beds(branch_id, unit_id, name, kind, sort) select branch_id, unit_id, 'عمليات تجريبية 9', kind, 99 from inpatient.beds where id = ${T.rooms[0]}`); const R2 = await db.val(`select id from inpatient.beds where name = 'عمليات تجريبية 9'`);
  const s1 = await db.admit(1, 1, D + '07:00'), s2 = await db.admit(2, 2, D + '07:05'); await db.at(D + '08:00'); const A = await T.book(s1, D + '10:00'), two = { ...T.bk, stay: s2, room: R2, starts: D + '10:30' };
  const free = (await db.op(21, 'book', two)).op.id; assert.match(await db.val(`select reason from hospital.audit where object = '${free}' and action = 'booked'`), /الجراح د. تجريبي 1 له/, 'not chosen: booked as today, and named'); await db.op(21, 'cancel', { op: free, reason: 'سبب تجريبي' }); await db.me(1); await db.choose('op_both_reason');
  await db.noop(21, 'book', two, /الجراح د. تجريبي 1 له .* من .* إلى .*سبب الجمع/); await db.noop(21, 'book', { ...two, surgeon: 'د. تجريبي 7' }, /طبيب التخدير د. تجريبي 2/); await db.noop(21, 'book', { ...two, surgeon: ' د. تجريبي 1 ', anaesthetist: 'د. تجريبي 8' }, /الجراح/); await db.noop(21, 'book', { ...two, both: ' ' }, /سبب الجمع/);
  const B = (await db.op(21, 'book', { ...two, surgeon: 'د. تجريبي 7', anaesthetist: 'د. تجريبي 8' })).op.id; await db.noop(21, 'book', { ...two, op: B }, /سبب الجمع/); await db.op(21, 'book', { ...two, op: B, both: 'الأولى تنتهي مبكرًا' }); assert.match(await db.val(`select reason from hospital.audit where object = '${B}' and action = 'rebooked' order by id desc limit 1`), /الأولى تنتهي مبكرًا/);
  // after the first one: no question
  await db.op(21, 'book', { ...two, op: B, starts: D + '11:00' }); await db.op(21, 'cancel', { op: A, reason: 'سبب تجريبي' }); await db.op(21, 'book', { ...two, op: B, starts: D + '10:00' });
  // one patient, two beds
  await db.me(1); const bed = (await db.q(`select d.id from inpatient.beds d join inpatient.units u on u.id = d.unit_id where d.branch_id = '${ZM}' and u.counted and d.kind = 'normal' and not exists (select 1 from inpatient.stay_beds g where g.bed_id = d.id) order by d.id limit 2`)).map(x => x.id);
  const book = (b, at, n = '2', who = 3) => db.rpc('inpatient_act', { p_branch: ZM, p_action: 'book', p: { bed_id: String(b), patient_id: patient(who), arrive: at, nights: n, doctor: 'د. تجريبي 1', source: 'direct', source_name: '', payer: 'cash' } }); await book(bed[0], '2026-12-29T10:00');
  await assert.rejects(() => book(bed[1], '2026-12-30T10:00'), /المريض له حجز قائم على .* من .* إلى/); await book(bed[1], '2026-12-30T10:00', '2', 4); await book(bed[0], '2027-01-05T10:00');
  const b = await db.val(`select id from inpatient.bookings where patient_id = '${patient(3)}' order by arrive_at limit 1`); await db.rpc('inpatient_act', { p_branch: ZM, p_action: 'cancel', p: { id: b, reason: 'other_bed', accounts_agreed: true } }); await book(bed[0], '2026-12-29T11:00', '1');
  console.log('one-place-at-a-time-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
