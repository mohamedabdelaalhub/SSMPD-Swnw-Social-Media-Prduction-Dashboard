// ci:fast
// 20270104440000 on PGlite (check I-F04, I-F26): a booking that changes to another operation, surgeon or anaesthesia needs its forms and its preparation again; a new hour or room does not;
// an operation never stays without its surgeon or its anaesthetist.
const { way, boot, assert } = require('./helpers/hospital-check-fixes.cjs');
(async () => {
  await way('operation_change_new_consent');
  const db = await boot('operation_change_new_consent', { on: ['operations'] }), T = await db.theatre(), s1 = await db.admit(1, 1, '2026-12-28T07:00'); await db.at('2026-12-28T08:00');
  const op = await T.book(s1, '2026-12-28T10:00'), change = async o => { const b = await db.op(21, 'book', { ...T.bk, op, stay: s1, starts: '2026-12-28T10:00', ...o }); return b.op; }, open = x => x.open.filter(z => !z.waived).map(z => z.label.replace(/ موقّع$/, ''));
  await T.ready(op); let x = await change({ starts: '2026-12-28T11:00', room: T.rooms[1], minutes: '90' }); assert.deepEqual([open(x), Object.keys(x.forms).length], [[], 2], 'the hour, the room and the length change nothing');
  // the surgeon alone: his form and the preparation; the anaesthesia form stays
  x = await change({ surgeon: 'د. تجريبي 7' }); assert.deepEqual(open(x), ['بند تجهيز تجريبي 1', 'بند تجهيز تجريبي 2', 'إقرار الجراحة']); assert.deepEqual([Object.keys(x.forms), x.ready[0].note, x.team.map(t => t.name)], [['anaesthesia'], 'تم قبل تغيير الحجز', ['د. تجريبي 7', 'د. تجريبي 2']]);
  await db.at('2026-12-28T10:00'); await db.noop(23, 'time', { op, step: 'in' }, /إقرار الجراحة/);
  // the anaesthesia alone, then another operation: both forms; what was put off does not cover the new operation
  await T.ready(op); x = await change({ surgeon: 'د. تجريبي 7', anaesthesia: 'spinal' }); assert.deepEqual([open(x).slice(2), Object.keys(x.forms)], [['إقرار التخدير'], ['surgery']]); await db.op(31, 'waive', { op, steps: x.open.map(z => z.step), reason: 'حالة منقذة للحياة · تجربة' });
  x = await change({ surgeon: 'د. تجريبي 7', anaesthesia: 'spinal', guide: T.G[1] }); assert.deepEqual([open(x).length, Object.keys(x.forms).length, x.waivers.length], [4, 0, 3]); assert(x.waivers.every(w => /قبل تغيير الحجز/.test(w.label))); await db.op(31, 'waive', { op, steps: x.open.map(z => z.step), reason: 'حالة منقذة للحياة · تجربة' });
  // nothing is lost: every form with its picture, and the log says what was retired
  assert.deepEqual(await db.q(`select kind, count(*)::int n, count(replaced_at)::int r, count(file_id)::int f from hospital.op_forms where op_id = '${op}' group by 1 order by 1`), [{ kind: 'anaesthesia', n: 2, r: 2, f: 2 }, { kind: 'surgery', n: 2, r: 2, f: 2 }]);
  assert.deepEqual((await db.q(`select before->'retired' r from hospital.audit where object = '${op}' and action = 'rebooked' order by id`)).map(z => z.r), [null, ['surgery'], ['anaesthesia'], ['surgery', 'anaesthesia']]);
  // the team: before the room by the booking only; inside, never without one; the closing says so
  const mem = async r => (await T.see(op)).op.team.find(t => t.role === r); await db.noop(23, 'team_end', { op, id: (await mem('surgeon')).id }, /تعديل الحجز/); await db.op(23, 'time', { op, step: 'in' }); const old = await mem('surgeon'); await db.noop(23, 'team_end', { op, id: old.id }, /دون جراح/); await db.noop(23, 'team_end', { op, id: (await mem('anaesthetist')).id }, /دون طبيب تخدير/);
  await db.op(23, 'team_add', { op, role: 'surgeon', name: 'د. تجريبي 8' }); await db.op(23, 'team_end', { op, id: old.id }); await db.op(23, 'team_add', { op, role: 'nurse', name: 'ممرض تجريبي 4' }); await db.op(23, 'team_end', { op, id: (await mem('nurse')).id }); await db.noop(23, 'team_end', { op, id: old.id }, /غير موجود/);
  await db.exec(`update hospital.op_team set ended_at = now(), ended_by = by_id where op_id = '${op}' and role = 'surgeon'`); assert((await T.see(op)).op.close_missing.includes('اسم الجراح في الفريق'));
  console.log('operation-change-new-consent-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
