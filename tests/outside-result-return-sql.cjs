// ci:fast
// 20270101350000 on PGlite (check I-F08): a result of an outside laboratory is returned before its approval, with a reason; the right paper and its critical notice follow; what was returned is kept, and
// nothing leaves the record without its copy, whoever writes.
const { way, boot, assert, id, patient, ZM } = require('./helpers/hospital-check-fixes.cjs'), { rollback } = require('./helpers/hospital-db.cjs');
(async () => {
  await way('outside_result_return');
  const db = await boot('outside_result_return', { clock: false }); await db.lab(); await db.call(1, 'lab_rad_mode', 'mode', { mode: 'outside', lab: 'معمل خارجي تجريبي' }); await db.call(1, 'lab_rad_setup', 'staff_add', { admin_id: id(28), duty: 'lab_tech' }); await db.call(1, 'lab_rad_setup', 'staff_add', { admin_id: id(29), duty: 'storekeeper' });
  const A = (who, a, p) => db.call(who, 'lab_rad_outside_act', a, p), no = (who, a, p, re) => db.no(who, 'lab_rad_outside_act', a, p, re), file = n => db.val(`insert into public.patient_files(patient_id, category, file_name, mime_type) values ($1, 'lab_result', $2, 'application/pdf') returning id`, [patient(1), n]), row = (v, o) => v.orders.find(x => x.id === o);
  const o = await db.ask(1, 'F-1'); await db.call(24, 'lab_rad_sample_act', 'collect', { id: o }); await A(24, 'send', { id: o, carrier: 'مندوب تجريبي' }); const wrong = await file('خطأ.pdf'), right = await file('صح.pdf'), back = { id: o, reason: 'ملف غير صحيح' };
  await no(25, 'return', back, /لم تصل/); await A(24, 'arrive', { id: o, file_id: wrong, critical: false });
  // who, and with a reason
  await no(28, 'return', back, /مدير المعمل/); await no(29, 'return', back, /مدير المعمل/); await no(25, 'return', { id: o, reason: ' ' }, /سبب/); await assert.rejects(() => db.exec(`delete from lab_rad.outside_arrivals`), /لا يُحذف/, 'whoever writes'); await assert.rejects(() => db.exec(`update lab_rad.outside_arrivals set critical = false`), /لا يُعدَّل/);
  let v = row(await A(25, 'return', back), o); assert.deepEqual([v.status, v.arrived, v.files, v.returned.reason], ['started', null, [], 'ملف غير صحيح']); await no(25, 'approve', { id: o }, /لم تصل/);
  // recorded again, by its own recorder returned for the forgotten critical value, then right
  const now = await db.val(`select to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI')`); await A(24, 'arrive', { id: o, file_id: right, critical: false }); await A(24, 'return', { id: o, reason: 'قيمة حرجة لم تُسجَّل' });
  v = row(await A(24, 'arrive', { id: o, file_id: right, critical: true, critical_text: 'مؤشر 4', told_name: 'د. تجريبي 1', told_role: 'doctor', told_at: now, method: 'phone', read_back: true }), o); assert.deepEqual([v.status, v.arrived.critical, v.files.map(f => f.name), v.returned], ['reported', true, ['صح.pdf'], null]);
  await A(25, 'approve', { id: o }); await no(25, 'return', back, /اعتُمدت/); assert.deepEqual(await db.q(`select arrival->>'file_id' f, reason, returned_by::text b from lab_rad.outside_returns order by id`), [{ f: wrong, reason: 'ملف غير صحيح', b: id(25) }, { f: right, reason: 'قيمة حرجة لم تُسجَّل', b: id(24) }]);
  await assert.rejects(() => db.exec('delete from lab_rad.outside_returns'), /لا يُحذف/); assert.equal(await db.val(`select count(*)::int from public.patient_files where id = '${wrong}'`), 1, 'the archive keeps the file');
  // like every table of the module: the wall, the row security, no client; and the history stops the way back
  assert.deepEqual(await db.q(`select c.relrowsecurity r, exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall') w, has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') a from pg_class c where c.oid = 'lab_rad.outside_returns'::regclass`), [{ r: true, w: true, a: false }]);
  await assert.rejects(() => db.exec(rollback('20270101350000_outside_result_return.sql')), /سجلها/); await db.exec('rollback');
  console.log('outside-result-return-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
