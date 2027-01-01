// ci:fast
// 20261230300000 on PGlite: the module is off until its row says so, separation by branch and by duty, orders by hand and from the doctor's own request, the payment
// check point, samples (draw, receive with the label's number, reject with a reason and a new draw), applying twice, and the way back.
const assert = require('node:assert/strict');
const { boot, scene, common, outside, PARTS, ZM, SONO, id, patient, swnwPatient } = require('./helpers/lab-rad-db.cjs');
(async () => {
  const db = await boot({ parts: 0 }), before = await outside(db);
  await db.up(0); assert.equal(await outside(db), before, 'nothing outside the module changed');
  await assert.rejects(() => db.up(0), /من قبل/); await db.exec('rollback');
  // off: a row exists, nobody sees anything
  assert.deepEqual(await db.q('select enabled e, lab_on l, radiology_on r from lab_rad.settings'), [{ e: false, l: false, r: false }]);
  for (const who of ['owner', 'gm', 'tech1']) { await db.as(who); assert.deepEqual(await db.rpc('lab_rad_branches', {}), []); await assert.rejects(() => db.rpc('lab_rad_home', { p_branch: ZM }), e => e.code === '42501'); }
  await db.down(0); assert.equal(await outside(db), before, 'the rollback leaves nothing'); await db.up(0);
  // on, but every part is closed until the super admin opens it
  await db.exec(`update lab_rad.settings set enabled = true where branch_id = '${ZM}'`); await db.as('owner');
  await assert.rejects(() => db.rpc('lab_rad_samples', { p_branch: ZM }), /لم يُفتح/);
  const set = await scene(db); const c = await common(db, assert); assert.equal(c.tables, 8); assert.equal(c.doors, 7);
  await db.as('owner'); assert.deepEqual((await db.rpc('lab_rad_branches', {})).map(b => b.id), [ZM]);
  // the owner sets up but does no clinical step; a manager of the lab adds tests, not staff
  let v = await db.rpc('lab_rad_home', { p_branch: ZM }); assert.deepEqual([v.can.setup, v.can.sample, v.can.approve, v.can.report], [true, false, false, false]); assert.equal(v.setup_mode, true);
  await assert.rejects(() => db.sample('order', {}), e => e.code === '42501'); await assert.rejects(() => set('staff_add', { admin_id: id(4), duty: 'lab_tech' }), /له هذا الفرع/);
  await db.as('manager'); await assert.rejects(() => set('staff_add', { admin_id: id(21), duty: 'lab_manager' }), e => e.code === '42501'); await assert.rejects(() => set('part', { part: 'lab_on', on: false }), e => e.code === '42501');
  await assert.rejects(() => set('test', { kind: 'lab', lab_unit: 'chemistry', name: 'فحص آخر', code: 'F-001' }), /الكود مستخدم/); assert.deepEqual((await set('view', {})).people, [], 'the list of accounts is the super admin\'s');
  await db.as('officer'); await assert.rejects(() => db.sample('collect', { id: id(1) }), e => e.code === '42501');
  // orders by hand
  await db.as('tech1'); const found = await db.rpc('lab_rad_patients', { p_branch: ZM, p_q: 'مريض تجريبي' }); assert.equal(found.length, 20); assert.deepEqual(Object.keys(found[0]).sort(), ['age', 'file_no', 'id', 'name', 'sex']); assert.deepEqual(await db.rpc('lab_rad_patients', { p_branch: ZM, p_q: '%%' }), []);
  const o = { patient_id: patient(1), test_ids: [db.test['F-001']], source: 'clinics', payer: 'cash' };
  for (const [p, m] of [[{ ...o, test_ids: [] }, /اختر الفحص/], [{ ...o, patient_id: swnwPatient(1) }, /اختر المريض/], [{ ...o, source: '' }, /المصدر/], [{ ...o, payer: '' }, /نوع الدفع/], [{ ...o, test_ids: [db.test['X-001']] }, /غير موجود/], [{ ...o, age_value: 'س' }, /بالأرقام/], [{ ...o, age_value: 5 }, /وحدة السن/]]) await assert.rejects(() => db.sample('order', p), m);
  await assert.rejects(() => db.query(`insert into lab_rad.orders(branch_id, patient_id, test_id, source, payer, is_test, created_by) values ('${ZM}', '${swnwPatient(1)}', ${db.test['F-001']}, 'clinics', 'cash', true, '${id(21)}')`), /أرشيف هذا الفرع/, 'the database refuses too');
  const one = await db.order(1, 'F-001'); await assert.rejects(() => db.sample('order', o), /مطلوب لهذا المريض بالفعل/);
  v = await db.rpc('lab_rad_samples', { p_branch: ZM }); assert.deepEqual([v.orders.length, v.orders[0].status, v.orders[0].tube, v.orders[0].pay.asked, v.orders[0].age_value], [1, 'waiting', 'أنبوبة تجريبية 1', false, 40]);
  // the doctor's request: taken once, only this branch, or set aside with a reason
  await db.exec(`insert into public.patient_lab_requests(patient_id, doctor_name, tests, others_text) values ('${patient(2)}', 'د. تجريبي 1', '["CBC","تحليل غير موجود"]', ''), ('${patient(3)}', 'د. تجريبي 2', '["CBC"]', ''), ('${swnwPatient(1)}', 'د. تجريبي سونو', '["CBC"]', '')`);
  v = await db.rpc('lab_rad_samples', { p_branch: ZM }); assert.equal(v.requests.length, 2); const [r1, r2] = v.requests; assert.deepEqual([r1.labels, r1.age], [['CBC', 'تحليل غير موجود'], 32]);
  await assert.rejects(() => db.sample('order', { ...o, patient_id: patient(5), request_id: r1.id }), /أُخذ من قبل أو غير موجود/, 'a request belongs to its patient');
  v = await db.sample('order', { ...o, patient_id: r1.patient_id, request_id: r1.id, doctor: r1.doctor, not_done: 'تحليل غير موجود' }); assert.equal(v.requests.length, 1); assert.equal(v.orders.length, 2);
  await assert.rejects(() => db.sample('order', { ...o, patient_id: r1.patient_id, request_id: r1.id }), /أُخذ من قبل/); await assert.rejects(() => db.sample('aside', { request_id: r2.id, reason: '' }), /اكتب السبب/);
  assert.equal((await db.sample('aside', { request_id: r2.id, reason: 'طلب مكرر' })).requests.length, 0); assert.equal((await db.q('select count(*)::int n from public.patient_lab_requests'))[0].n, 3, 'the doctor\'s forms are only read');
  // the payment check point: today it stops nothing; when it answers «no», the sample is not drawn
  await db.exec(`create or replace function lab_rad.pay_check(p_order uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$ select '{"asked": true, "ok": false, "words": "الفحص غير مسدد"}'::jsonb $$`);
  await assert.rejects(() => db.sample('collect', { id: one }), /غير مسدد/);
  await db.exec(`create or replace function lab_rad.pay_check(p_order uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$ select '{"asked": false}'::jsonb $$`);
  // draw → reject → draw again → receive with the label's number
  const row = x => x.orders.find(q => q.id === one); await assert.rejects(() => db.sample('receive', { id: one, code: 'x' }), /لا توجد عينة/);
  v = row(await db.sample('collect', { id: one })); assert.deepEqual([v.status, v.sample.code, v.sample.collected_by], ['collected', 'ZM-S000001', 'فني تجريبي 1']); await assert.rejects(() => db.sample('collect', { id: one }), /من قبل/);
  await assert.rejects(() => db.sample('reject', { id: one, reason: '', redo: true }), /سبب الرفض/); await assert.rejects(() => db.sample('reject', { id: one, reason: 'other', redo: true }), /اكتب سبب/); await assert.rejects(() => db.sample('reject', { id: one, reason: 'hemolyzed' }), /إعادة السحب/);
  v = row(await db.sample('reject', { id: one, reason: 'insufficient', redo: true })); assert.deepEqual([v.status, v.sample.reject_reason], ['rejected', 'insufficient']);
  v = row(await db.sample('collect', { id: one })); assert.deepEqual([v.sample.code, v.sample.attempt], ['ZM-S000002', 2]);
  await assert.rejects(() => db.sample('receive', { id: one, code: 'ZM-S000001' }), /لا يطابق/); v = await db.sample('receive', { id: one, code: 'ZM-S000002' }); assert.equal(row(v).status, 'received'); assert.deepEqual(v.today, { drawn: 2, rejected: 1 });
  await assert.rejects(() => db.sample('close', { id: one, reason: 'خطأ' }), /بعد تنفيذه/);
  // rejected without a new draw closes the order, with the reason kept
  const two = await db.order(6, 'F-002'); await db.sample('collect', { id: two }); await db.sample('reject', { id: two, reason: 'label', redo: false }); assert.equal((await db.q(`select status s, close_reason r from lab_rad.orders where id = '${two}'`))[0].s, 'closed');
  const three = await db.order(7, 'F-002', { source: 'emergency' }); assert.equal((await db.rpc('lab_rad_samples', { p_branch: ZM })).orders[0].id, three, 'emergency first'); await assert.rejects(() => db.sample('close', { id: three, reason: '' }), /سبب الإلغاء/); await db.sample('close', { id: three, reason: 'اعتذر المريض' });
  const log = await db.rpc('lab_rad_log', { p_branch: ZM }); assert(log.some(l => l.action === 'sample_rejected' && l.by === 'فني تجريبي 1') && log.some(l => l.action === 'staff_add'));
  // the owner with another branch picked sees no names
  await db.as('owner'); await db.q(`insert into public.admin_active_branch values ('${id(1)}', '${SONO}')`); await assert.rejects(() => db.rpc('lab_rad_samples', { p_branch: ZM }), /اختر الفرع/); await db.q('delete from public.admin_active_branch');
  // a second branch: its own row, its own tests, no crossing
  await db.exec(`insert into lab_rad.settings(branch_id, enabled, lab_on) values ('${SONO}', true, true)`); v = await db.rpc('lab_rad_samples', { p_branch: SONO }); assert.deepEqual([v.orders, v.tests, v.requests.length], [[], [], 1]);
  await db.as('tech1'); await assert.rejects(() => db.rpc('lab_rad_samples', { p_branch: SONO }), e => e.code === '42501');
  // a real order stops the rollback
  await db.q('update lab_rad.orders set is_test = false'); await assert.rejects(() => db.down(0), /حقيقية/); await db.exec('rollback');
  await db.q('update lab_rad.orders set is_test = true'); await db.down(0); assert.equal((await db.q(`select to_regnamespace('lab_rad') n`))[0].n, null);
  console.log('lab-rad-samples-sql: ok'); process.exit(0);
})().catch(e => { console.error(e.message, (e.stack || '').split('\n').filter(l => /tests/.test(l)).slice(0, 4).join('\n')); process.exit(1); });
