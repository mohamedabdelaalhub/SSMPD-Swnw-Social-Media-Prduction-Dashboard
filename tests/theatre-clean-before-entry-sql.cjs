// ci:fast
// 20270104445000 on PGlite (check O-F20, O-F21): the next patient waits for the cleaning of the operating room, or a written reason for this very cleaning; the cleaning after a case is not worked while a
// patient is inside; a room with a patient inside is not free.
const { way, boot, assert, id } = require('./helpers/hospital-check-fixes.cjs');
(async () => {
  await way('theatre_clean_before_entry');
  const db = await boot('theatre_clean_before_entry', { on: ['operations', 'housekeeping'] }), T = await db.theatre(), D = '2026-12-28', H = (who, a, p) => db.call(who, 'hospital_housekeeping_act', a, p), noH = (who, a, p, re) => db.no(who, 'hospital_housekeeping_act', a, p, re); await db.give(24, 'cleaner', 'cleaning_requester');
  const s = {}; for (const n of [1, 2, 3]) s[n] = await db.admit(n, n, D + 'T07:0' + n); const ward = await db.val(`select unit_id from inpatient.beds where id = (select bed_id from inpatient.stay_beds where stay_id = '${s[1]}')`); await db.at(D + 'T08:00');
  const A = await T.book(s[1], D + 'T09:00'), B = await T.book(s[2], D + 'T11:00'), late = await T.book(s[3], D + 'T20:00'); for (const o of [A, B, late]) await T.ready(o);
  // the room is busy: no booking before the patient inside is expected to leave, and the time that passed does not make it free
  await db.at(D + 'T08:30'); await T.time(A, 'in'); await db.noop(21, 'book', { ...T.bk, stay: s[3], op: late, starts: D + 'T08:40', minutes: '10' }, /فيها مريض الآن/); await db.at(D + 'T10:15'); await db.noop(21, 'book', { ...T.bk, stay: s[3], op: late, starts: D + 'T10:20', minutes: '10' }, /فيها مريض الآن/);
  await db.op(21, 'book', { ...T.bk, stay: s[3], op: late, starts: D + 'T10:40', minutes: '10' }); await db.op(21, 'book', { ...T.bk, stay: s[3], op: late, starts: D + 'T20:00' });
  await db.exec(`update hospital.operations set anaesthesia_at = in_at, incision_at = in_at, end_at = '2026-12-28T10:25+02', left_at = '2026-12-28T10:25+02', back_at = '2026-12-28T10:25+02', ends_at = '2026-12-28T10:25+02', clean_job = hospital.clean_open(branch_id, 'b:' || room_id) where id = '${A}'`);
  // the cleaning is a step of the next operation only when its time is near
  await db.at(D + 'T10:30'); const open = async o => (await T.see(o)).op.open.map(z => [z.label, z.waived]), J = 'j:' + (await db.val(`select clean_job from hospital.operations where id = '${A}'`)); assert.deepEqual([await open(B), await open(late)], [[['تنظيف غرفة العمليات', false]], []]); await db.noop(23, 'time', { op: B, step: 'in' }, /تنظيف غرفة العمليات/); await db.noop(23, 'time', { op: late, step: 'in' }, /تنظيف غرفة العمليات/);
  await H(24, 'start', { id: J }); await db.noop(23, 'time', { op: B, step: 'in' }, /تنظيف غرفة العمليات/);
  // a life-saving case: the reason lets him in, and the cleaning waits until he leaves
  await db.op(31, 'waive', { op: B, steps: (await T.see(B)).op.open.map(z => z.step), reason: 'حالة منقذة للحياة · تجربة' }); assert.deepEqual(await open(B), [['تنظيف غرفة العمليات', true]]); await db.op(23, 'time', { op: B, step: 'in' }); await noH(24, 'done', { id: J }, /المريض داخل الغرفة/); await H(24, 'ask', { place_key: 'b:' + T.rooms[0], kind: 'spill', dept: 'العمليات' }); const spill = 'j:' + (await db.val(`select id from hospital.clean_jobs where kind = 'spill'`)); await H(24, 'start', { id: spill }); await H(24, 'done', { id: spill });
  assert(!(await T.see(B)).op.close_missing.some(x => /تنظيف/.test(x)), 'inside, it is no longer a step of this operation');
  // after him the room has a new cleaning: the old reason covers nothing, and every open request is finished first
  await db.exec(`update hospital.operations set anaesthesia_at = in_at, incision_at = in_at, end_at = '2026-12-28T11:30+02', left_at = '2026-12-28T11:30+02', back_at = '2026-12-28T11:30+02', ends_at = '2026-12-28T11:30+02', clean_job = hospital.clean_open(branch_id, 'b:' || room_id) where id = '${B}'`); await db.at(D + 'T19:30');
  assert.deepEqual(await open(late), [['تنظيف غرفة العمليات', false]]); await H(24, 'done', { id: J }); assert.equal((await open(late)).length, 1); const J2 = 'j:' + (await db.val(`select clean_job from hospital.operations where id = '${B}'`)); await H(24, 'start', { id: J2 }); await H(24, 'done', { id: J2 }); assert.deepEqual(await open(late), []);
  await H(24, 'ask', { place_key: 'b:' + T.rooms[0], kind: 'theatre_prep', dept: 'العمليات' }); assert.equal((await open(late)).length, 1, 'a room under preparation is not ready'); const P = 'j:' + (await db.val(`select id from hospital.clean_jobs where kind = 'theatre_prep'`)); await H(24, 'start', { id: P }); await H(24, 'done', { id: P }); await db.op(23, 'time', { op: late, step: 'in' });
  // no housekeeping service: «الغرفة نظيفة» on the operation before is the answer
  await db.exec(`update hospital.branch_services set is_on = false where service = 'housekeeping'; update hospital.operations set anaesthesia_at = in_at, incision_at = in_at, end_at = '2026-12-28T19:40+02', left_at = '2026-12-28T19:40+02', back_at = '2026-12-28T19:40+02', ends_at = greatest(starts_at + interval '1 minute', '2026-12-28T19:40+02') where id = '${late}'`); await db.at(D + 'T20:10');
  const last = await T.book(s[1], D + 'T20:30'); await T.ready(last); assert.equal((await open(last)).length, 1); await db.op(23, 'cleaned', { op: late }); assert.deepEqual(await open(last), []); await db.op(23, 'time', { op: last, step: 'in' });
  console.log('theatre-clean-before-entry-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
