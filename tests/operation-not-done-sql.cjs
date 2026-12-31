// ci:fast
// 20270101340000 on PGlite (check I-F07): a patient entered the room and the operation was not done: a reason and a signature end it, the room is free for the next one, the account gets marked rows
// without a price; after the incision there is no such way; an exam that started may be closed.
const { way, boot, assert, id, patient, ZM } = require('./helpers/hospital-check-fixes.cjs');
(async () => {
  await way('operation_not_done');
  const db = await boot('operation_not_done', { on: ['operations'] }), T = await db.theatre(), D = '2026-12-28T', no = db.noop, O = db.op, s = {}; for (const n of [1, 2]) s[n] = await db.admit(n, n, D + '07:0' + n);
  const ward = await db.val(`select unit_id from inpatient.beds where id = (select bed_id from inpatient.stay_beds where stay_id = '${s[1]}')`); await db.at(D + '08:00'); const A = await T.book(s[1], D + '09:00'), B = await T.book(s[2], D + '10:30'); await T.ready(A); await T.ready(B);
  const stop = { op: A, reason: 'هبوط ضغط بعد التخدير', next: 'b:' + T.rec[0], sig: T.sig };
  await no(28, 'abort', stop, /لم يدخل الغرفة/); await db.at(D + '09:00'); await T.time(A, 'in'); await db.at(D + '09:05'); await T.stage(A, 'in', 29, 'theatre_anaesthetist'); await T.time(A, 'anaesthesia'); await O(23, 'kit_issue', { op: A, lines: [{ name: 'صنف تجريبي 1', qty: '4' }] }); await O(28, 'item_add', { op: A, kind: 'implant', name: 'غرسة تجريبية', qty: '1' });
  // who, and what it needs
  await db.at(D + '09:20'); await no(23, 'abort', stop, /صلاحية|اختصاص/); await no(21, 'cancel', { op: A, reason: 'سبب تجريبي' }, /دخل المريض/); for (const [x, re] of [[{ reason: 'لا' }, /سبب/], [{ sig: '' }, /التوقيع/], [{ next: '' }, /أين/], [{ next: 'b:' + T.rooms[0] }, /أين/], [{ at: D + '09:30' }, /لم يأتِ/], [{ at: D + '09:01' }, /قبل آخر خطوة/]]) await no(28, 'abort', { ...stop, ...x }, re);
  let b = await O(28, 'abort', { ...stop, at: D + '09:15' }); assert.deepEqual([b.op.abort_reason, b.op.next, b.ops.find(o => o.id === A).aborted, new Date(b.op.end_at).toISOString()], ['هبوط ضغط بعد التخدير', 'b:' + T.rec[0], true, '2026-12-28T07:15:00.000Z']);
  await no(28, 'abort', stop, /من قبل/); await no(23, 'time', { op: A, step: 'incision' }, /لم تُجرَ/); await no(28, 'stage', { op: A, stage: 'cut', duty: 'theatre_surgeon', sig: T.sig, ok: ['0'], gauze: '1', tools: '1' }, /لم تُجرَ/); await db.me(22); b = await db.rpc('hospital_operations', { p_branch: ZM, p_op: A }); assert(b.notices.some(n => n.title === 'لم تُجرَ العملية' && n.urgent));
  // the patient goes on his way, the room is free and waits for its cleaning, the next one enters
  await db.at(D + '09:25'); await T.time(A, 'recovery'); await db.at(D + '09:50'); await T.time(A, 'back', { unit: ward }); await O(23, 'cleaned', { op: A }); await db.at(D + '10:30'); await T.time(B, 'in');
  // the closing: what was used, and nothing about the stages; an unused implant wants no signatures
  assert.deepEqual((await T.see(A)).op.close_missing, ['المستخدم من: صنف تجريبي 1', 'المستخدم من: غرسة تجريبية', 'توقيعا الصنف: غرسة تجريبية']); await O(23, 'item_use', { op: A, lines: (await T.see(A)).op.items.map(i => ({ id: i.id, used: i.kind === 'kit' ? '1' : '0' })) }); await O(23, 'kit_back', { op: A }); await O(23, 'close', { op: A });
  await db.me(1); for (const n of [21, 22]) await db.setup('assign', { duty: 'patient_accounts', admin_id: id(n) }); await db.me(21); const acc = (await db.board_()).files.find(f => f.stay_id === s[1]).id; await db.one(acc);
  assert.deepEqual((await db.q(`select name, amount from case_file.lines where account_id = '${acc}' and source = 'operation' order by id`)).map(l => [l.name, l.amount]), [['فتح غرفة العمليات · متوسطة · لم تُجرَ العملية', null], ['الجراح · د. تجريبي 1 · لم تُجرَ العملية', null], ['طبيب التخدير · د. تجريبي 2 · لم تُجرَ العملية', null], ['الإفاقة · بالدقيقة', null], ['صنف تجريبي 1', null]]);
  // after the incision, only the case's own steps; the way back is refused while such a case is recorded
  await db.at(D + '10:35'); await T.stage(B, 'in', 29, 'theatre_anaesthetist'); await T.time(B, 'anaesthesia'); await T.stage(B, 'cut', 28, 'theatre_surgeon', { ok: ['0'], gauze: '1', tools: '1' }); await T.time(B, 'incision'); await no(28, 'abort', { ...stop, op: B }, /الشق الجراحي/);
  await assert.rejects(() => db.exec(require('./helpers/hospital-db.cjs').rollback('20270101340000_operation_not_done.sql')), /لم تُجرَ/); await db.exec('rollback');
  // an exam on the machine: closed with a reason, and it leaves the account; one that ended is not
  await db.lab(); const x = await db.ask(1, 'X-1', { source: 'inpatient' }), E = (a, p) => db.call(26, 'lab_rad_exam_act', a, p); await E('start', { id: x, tech_id: id(26), doctor_id: id(27) }); await db.me(21); await db.one(acc); const n = () => db.val(`select count(*)::int from case_file.lines where account_id = '${acc}' and source = 'radiology' and not reversed and reverses is null`); assert.equal(await n(), 1);
  await db.no(26, 'lab_rad_exam_act', 'close', { id: x, reason: '' }, /سبب/); await E('close', { id: x, reason: 'المريضة حامل' }); await db.me(21); await db.one(acc); assert.equal(await n(), 0); const y = await db.ask(1, 'X-1', { source: 'inpatient' }); await E('start', { id: y, tech_id: id(26), doctor_id: id(27) }); await E('end', { id: y, films: '0' }); await db.no(26, 'lab_rad_exam_act', 'close', { id: y, reason: 'سبب تجريبي' }, /بعد تنفيذه/);
  console.log('operation-not-done-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
