// ci:fast
// 20270101370000 on PGlite (check I-F09): a patient who died on a bed leaves it when the mortuary receives him: the stay ends at the time of death, the bed goes to cleaning, no day is charged after it.
// The patient is picked from the beds and checked by the end of his file number; a case from outside, or not on a bed, touches no stay.
const { way, boot, assert, id, ZM } = require('./helpers/hospital-check-fixes.cjs');
(async () => {
  await way('death_ends_stay');
  const db = await boot('death_ends_stay', { on: ['mortuary'] }), D = n => `2026-12-${n}T`; await db.give(32, 'mortuary_worker'); await db.give(21, 'admission_office');
  const s1 = await db.admit(1, 1, D(20) + '13:00'), s2 = await db.admit(2, 2, D(20) + '13:00'); await db.at(D(22) + '15:00');
  const code = async k => db.val(`select right(x.patient_code, 4) from public.patients x join inpatient.stays y on y.patient_id = x.id where y.id = '${k}'`), c1 = await code(s1), c2 = await code(s2); assert.notEqual(c1, c2);
  await db.me(32); let b = await db.val(`select public.hospital_mortuary('${ZM}')`); assert.deepEqual(b.stays.map(x => x.id).sort(), [s1, s2].sort(), 'the worker sees who is on a bed');
  const base = { bracelet: b.next_code, name: 'اسم مكتوب', national_no: '', source: 'inner', died_at: D(22) + '14:30', in_at: D(22) + '14:50', drawer: '1' }, rec = (x, no) => no ? db.no(32, 'hospital_mortuary_act', 'receive', { ...base, ...x }, no) : db.call(32, 'hospital_mortuary_act', 'receive', { ...base, ...x });
  await rec({}, /اختر المريض/); await rec({ source: 'emergency' }, /اختر المريض/); await rec({ stay_id: s1 }, /رقم الملف لا يطابق/); await rec({ stay_id: s1, file_no: c1.slice(1) }, /رقم الملف لا يطابق/); await rec({ stay_id: s1, file_no: c2 }, /رقم الملف لا يطابق/); await rec({ stay_id: id(9), file_no: c1 }, /ليس على سرير/); await rec({ stay_id: s1, file_no: c1, died_at: D(20) + '12:00' }, /قبل دخول/);
  assert.equal(await db.val('select count(*)::int from inpatient.stays where ended_at is not null'), 0);
  b = await rec({ stay_id: s1, file_no: c1 }); const row = (await db.q('select * from hospital.mortuary_cases'))[0], name = await db.val(`select full_name from public.patients x join inpatient.stays y on y.patient_id = x.id where y.id = '${s1}'`); assert.equal(row.stay_id, s1); assert.equal(row.name, name, 'the name is the file’s, not what was typed'); assert.ok((b.cases.find(c => c.code === row.code) || {}).bed, JSON.stringify(Object.keys(b)));
  assert.equal(await db.val(`select to_char(ended_at at time zone 'Africa/Cairo', 'DD HH24:MI') from inpatient.stays where id = '${s1}'`), '22 14:30'); assert.equal(await db.val(`select count(*)::int from inpatient.stay_beds where stay_id = '${s1}' and ended_at is null`), 0); assert.equal(await db.val('select count(*)::int from inpatient.cleanings'), 1); assert.equal(await db.val(`select ended_at is null from inpatient.stays where id = '${s2}'`), true);
  assert.deepEqual(await db.q(`select duty, urgent from hospital.notices where title ~ 'الوفاة'`), [{ duty: 'admission_office', urgent: true }]); await rec({ bracelet: b.next_code, stay_id: s1, file_no: c1, drawer: '9' }, /ليس على سرير/);
  // no day is charged after it
  const days = k => db.val(`select count(*)::int from inpatient.stays y, lateral case_file.days(y.branch_id, y.started_at, coalesce(y.ended_at, public.tnow()), y.ended_at is not null) where y.id = '${k}'`), had = [await days(s1), await days(s2)]; await db.at(D(25) + '15:00'); assert.equal(await days(s1), had[0]); assert.ok(await days(s2) > had[1]);
  // from outside, or on no bed: as before
  const at = { died_at: D(25) + '10:00', in_at: D(25) + '11:00' }; b = await rec({ ...at, bracelet: b.next_code, source: 'outside', stay_id: s2, drawer: '2' }); b = await rec({ ...at, bracelet: b.next_code, source: 'emergency', no_stay: true, drawer: '3' }); assert.equal(await db.val('select count(*)::int from hospital.mortuary_cases where stay_id is null'), 2); assert.equal(await db.val(`select ended_at is null from inpatient.stays where id = '${s2}'`), true);
  console.log('death-ends-stay-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
