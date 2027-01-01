// An invented operation of a stay, written straight into the tables with everything done except its closing: 80 minutes in the room for 60 planned, 30 minutes of recovery, one row of every kind.
// closedOperation(db, stay, { t: the time it entered, no, room: 0 | 1 }) → its id. Then the real «close» of hospital_operations_act accepts it.
const { ZM, id, JPG } = require('./hospital-db.cjs');
exports.closedOperation = async (db, stay, { t, no = '1', room = 0 }) => {
  const at = m => `('${t}'::timestamp at time zone 'Africa/Cairo' + interval '${m} minutes')`, by = id(24);
  await db.exec(`insert into hospital.op_guide(branch_id, name, category, minutes, updated_by) values ('${ZM}', 'عملية تجريبية 1', 'متوسطة', 60, '${by}') on conflict do nothing`);
  const op = (await db.q(`insert into hospital.operations(branch_id, no, is_test, stay_id, patient_id, guide_id, name, category, room_id, starts_at, ends_at, minutes, surgeon, anaesthetist, anaesthesia, in_at, anaesthesia_at, incision_at, end_at, left_at, recovery_at, back_at, back_unit, created_by)
    select '${ZM}', 'تجريبي-${no}', true, y.id, y.patient_id, (select id from hospital.op_guide where branch_id = '${ZM}' limit 1), 'عملية تجريبية 1', 'متوسطة', (select id from inpatient.beds where branch_id = '${ZM}' and kind = 'operating_room' order by id offset ${room} limit 1), ${at(0)}, ${at(80)}, 60, 'د. تجريبي 1', 'د. تجريبي 2', 'general',
      ${at(0)}, ${at(5)}, ${at(15)}, ${at(75)}, ${at(80)}, ${at(80)}, ${at(110)}, (select id from inpatient.units where branch_id = '${ZM}' and counted order by id limit 1), '${by}' from inpatient.stays y where y.id = $1 returning id`, [stay]))[0].id;
  await db.exec(`insert into hospital.op_team(branch_id, op_id, role, name, by_id) values ${[['surgeon', 'د. تجريبي 1'], ['assistant', 'د. تجريبي 5'], ['anaesthetist', 'د. تجريبي 2'], ['nurse', 'ممرض تجريبي 4'], ['other', 'فني تجريبي 6']].map(([r, n]) => `('${ZM}', '${op}', '${r}', '${n}', '${by}')`)};
    insert into hospital.op_stages(branch_id, op_id, stage, lines, need, gauze, tools, samples, opened_by, done_at) select '${ZM}', '${op}', s, '["بند تجريبي"]', '{theatre_surgeon}', g, g, x, '${by}', ${at(80)} from (values ('in', null::int, null), ('cut', 1, null), ('out', 1, 'none')) v(s, g, x)`);
  const file = (await db.q(`select hospital.file_add('${ZM}', 'operations', 'photo', 'ملف تجريبي', $1, '${by}') v`, [JSON.stringify({ mime: 'image/jpeg', b64: JPG })]))[0].v;
  await db.exec(`insert into hospital.op_forms(branch_id, op_id, kind, who, signs, file_id, by_id) values ('${ZM}', '${op}', 'surgery', 'patient', '{patient}', '${file}', '${by}'), ('${ZM}', '${op}', 'anaesthesia', 'patient', '{patient}', '${file}', '${by}');
    insert into hospital.op_items(branch_id, op_id, kind, name, qty, used, lot, supplier, sticker, signed_at, by_id) values ('${ZM}', '${op}', 'kit', 'باقة تجريبية 1', 2, 2, '', '', null, null, '${by}'), ('${ZM}', '${op}', 'extra', 'صنف تجريبي 9', 1.5, 1.5, '', '', null, ${at(60)}, '${by}'),
      ('${ZM}', '${op}', 'implant', 'غرسة تجريبية 1', 1, 1, 'LOT-0001', 'مورد تجريبي 1', '${file}', ${at(60)}, '${by}'), ('${ZM}', '${op}', 'rental', 'منظار تجريبي', 1, 1, '', '', null, ${at(60)}, '${by}')`);
  return op;
};
