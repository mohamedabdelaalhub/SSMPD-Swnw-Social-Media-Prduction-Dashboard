// ci:fast
// 20261230100000 on PGlite: the shared base of the hospital support services. Off = nobody has anything, the super admin included; no client function turns it on; the clinics have no row;
// duties per branch; settings with history; protected pictures with a reason and a log; two-person approvals (never the maker, never one person twice); notices; the live dry-run; the way back.
const assert = require('node:assert/strict');
const { boot, outside, walls, dry, mig, rollback, FILES, pic, ZM, SONO, id } = require('./helpers/hospital-db.cjs');
const F = FILES[0], no = e => e.code === '42501';
(async () => {
  let db = await boot({ upTo: '0' }); const before = await outside(db);
  await db.exec(mig(F)); assert.equal(await outside(db), before, 'nothing outside the new schema changed');
  await assert.rejects(() => db.exec(mig(F)), /من قبل/); await db.exec('rollback');
  assert.deepEqual(await walls(db, assert), ['hospital_admin', 'hospital_admin_act', 'hospital_file', 'hospital_home', 'hospital_notice_seen']);
  // off
  assert.deepEqual(await db.q('select branch_id::text b, support_on o from hospital.branches'), [{ b: ZM, o: false }], 'one hospital, off');
  for (const n of [1, 2, 4, 5, 6, 21]) { await db.me(n); assert.deepEqual(await db.rpc('hospital_home', {}), [], 'off: account ' + n); for (const b of [ZM, SONO]) { await assert.rejects(() => db.rpc('hospital_admin', { p_branch: b }), no); await assert.rejects(() => db.rpc('hospital_admin_act', { p_branch: b, p_action: 'service', p: { service: 'x', on: true } }), no); } }
  await db.me(0); await assert.rejects(() => db.rpc('hospital_home', {}), no);
  // back, and again
  await db.exec(rollback(F)); assert.equal(await outside(db), before); await db.exec(mig(F));
  // a service to try the shared pieces with
  await db.exec(`insert into hospital.services values ('trial', 'خدمة تجريبية', 1), ('other', 'خدمة أخرى', 2); insert into hospital.duties values ('worker', 'عامل', '{trial}', 1), ('head_a', 'مدير أ', '{trial}', 2), ('head_b', 'مدير ب', '{trial}', 3), ('id_viewer', 'المصرح له بصور البطاقات', '{trial}', 4), ('elsewhere', 'مهمة أخرى', '{other}', 5);
    insert into hospital.setting_keys(key, service, label, kind, unit, lo, hi, start, required) values ('round_times', 'trial', 'المواعيد', 'times', '', null, null, '["08:00","20:00"]', true), ('late_after', 'trial', 'التأخير', 'int', 'دقيقة', 1, 600, null, false), ('is_auto', 'trial', 'تلقائي', 'bool', '', null, null, 'true', false), ('steps', 'trial', 'الخطوات', 'lines', '', null, null, null, false);
    update hospital.branches set support_on = true`);
  await db.me(1); let h = await db.rpc('hospital_home', {}); assert.equal(h.length, 1); assert.deepEqual([h[0].name, h[0].setup, h[0].services], ['زمزم', true, []]);
  for (const n of [2, 4, 5, 6, 21]) { await db.me(n); assert.deepEqual(await db.rpc('hospital_home', {}), [], 'no duty: nothing · ' + n); await assert.rejects(() => db.rpc('hospital_admin', { p_branch: ZM }), no); await assert.rejects(() => db.admin('service', { service: 'trial', on: true }), no); }
  await db.me(1); await assert.rejects(() => db.rpc('hospital_admin', { p_branch: SONO }), no, 'the clinics have no row');
  let b = await db.admin('service', { service: 'trial', on: true }); assert.deepEqual(b.services.map(s => [s.code, s.on]), [['trial', true], ['other', false]]);
  // who does what: people of this branch only
  assert(b.people.some(p => p.name === 'موظف تجريبي 21') && !b.people.some(p => p.name === 'موظف تجريبي 4'));
  await assert.rejects(() => db.admin('assign', { duty: 'worker', admin_id: id(4) }), /يعمل في هذا الفرع/); await assert.rejects(() => db.admin('assign', { duty: 'x', admin_id: id(21) }), /المهمة/);
  for (const [n, d] of [[21, 'worker'], [22, 'head_a'], [23, 'head_b'], [24, 'id_viewer'], [25, 'elsewhere']]) b = await db.admin('assign', { duty: d, admin_id: id(n) });
  await assert.rejects(() => db.admin('assign', { duty: 'worker', admin_id: id(21) }), /مسجلة/);
  await db.me(21); h = await db.rpc('hospital_home', {}); assert.deepEqual([h[0].setup, h[0].services], [false, [{ code: 'trial', name: 'خدمة تجريبية' }]]);
  await db.me(25); assert.deepEqual(await db.rpc('hospital_home', {}), [], 'his service is closed');
  const access = (duties, s = 'trial') => db.query(`select hospital.access('${ZM}', $1, $2)`, [s, duties]);
  await db.me(21); await access(null); await access(['worker']); await assert.rejects(() => access(['head_a']), no); await assert.rejects(() => access(null, 'other'), no);
  await db.exec(`insert into public.admin_branches values ('${id(21)}', '${SONO}'); insert into public.admin_active_branch values ('${id(21)}', '${SONO}')`); await assert.rejects(() => access(null), /اختر المستشفى/, 'the branch picked now decides'); await db.exec(`delete from public.admin_active_branch; delete from public.admin_branches where admin_id = '${id(21)}' and branch_id = '${SONO}'`);
  // settings with history
  const set = (key, value) => db.admin('setting', { key, value }), val = async k => (await db.q(`select hospital.setting('${ZM}', '${k}') v`))[0].v;
  await db.me(1); assert.deepEqual(await val('round_times'), ['08:00', '20:00']); assert.equal(await val('late_after'), null, 'nobody set it: no guess');
  await assert.rejects(() => set('round_times', null), /مطلوب/); await assert.rejects(() => set('round_times', ['8']), /المواعيد/); await assert.rejects(() => set('late_after', '900'), /من 1 إلى 600/); await assert.rejects(() => set('late_after', 'x'), /رقم/); await assert.rejects(() => set('is_auto', 'yes'), /اختر/); await assert.rejects(() => set('nope', 1), /غير معروف/);
  await set('round_times', ['21:00', '09:00', '09:00']); await set('late_after', '20'); await set('late_after', '20'); await set('steps', [' خطوة 1 ', '', 'خطوة 2']); await set('is_auto', false); b = await set('late_after', null);
  assert.deepEqual([await val('round_times'), await val('late_after'), await val('steps'), await val('is_auto')], [['09:00', '21:00'], null, ['خطوة 1', 'خطوة 2'], false]);
  assert.equal((await db.q('select count(*)::int n from hospital.setting_history'))[0].n, 5, 'the same value again is no change'); assert(b.log.some(l => l.text === 'التأخير: 20 ← بدون' && l.by === 'موظف تجريبي 1')); assert(b.log.some(l => l.text === 'عامل: إضافة موظف تجريبي 21'));
  // names
  b = await db.admin('place_add', { kind: 'office', name: 'مكتب تجريبي 1' }); await assert.rejects(() => db.admin('place_add', { kind: 'office', name: 'مكتب تجريبي 1' }), /من قبل/); await assert.rejects(() => db.admin('place_add', { kind: 'X!', name: 'اسم' }), /النوع/);
  b = await db.admin('place_edit', { id: b.places_all[0].id, name: 'مكتب تجريبي 2', active: false }); assert.deepEqual([b.places_all[0].name, b.places_all[0].active, b.places.length], ['مكتب تجريبي 2', false, 0]);
  // pictures: a list never carries them; an identity needs the duty and a reason, and each opening is a row
  const add = (kind, p) => db.q(`select hospital.file_add('${ZM}', 'trial', $1, 'تجربة', $2, '${id(21)}') v`, [kind, JSON.stringify(p)]).then(r => r[0].v), open = (f, r) => db.rpc('hospital_file', { p_branch: ZM, p_file: f, p_reason: r });
  for (const p of [{}, { mime: 'image/jpeg', b64: '%%%' }, { mime: 'image/jpeg', b64: Buffer.alloc(300, 1).toString('base64') }, { mime: 'text/html', b64: pic.b64 }, { mime: 'image/png', b64: pic.b64 }]) await assert.rejects(() => add('id', p), /الصورة/);
  const card = await add('id', pic), photo = await add('photo', pic);
  await db.me(21); assert.equal((await open(photo, null)).b64, pic.b64); await assert.rejects(() => open(card, 'مطابقة الهوية'), no, 'the one who took it cannot open it again');
  await db.me(24); await assert.rejects(() => open(card, ''), /سبب/); assert.equal((await db.q('select count(*)::int n from hospital.private_views'))[0].n, 0); assert.deepEqual(await open(card, 'مطابقة الهوية'), pic); await db.me(1); await open(card, 'إجراء قانوني');
  assert.deepEqual((await db.q('select admin_id::text a, reason r, object o from hospital.private_views order by id')), [{ a: id(24), r: 'مطابقة الهوية', o: card }, { a: id(1), r: 'إجراء قانوني', o: card }]);
  for (const n of [4, 5, 25]) { await db.me(n); await assert.rejects(() => open(photo, 'سبب'), no); } await db.me(1); await assert.rejects(() => db.rpc('hospital_file', { p_branch: SONO, p_file: photo }), no);
  // two people
  const ask = by => db.q(`select hospital.approval_open('${ZM}', 'trial', 'o', array['head_a', 'head_b'], '${id(by)}') v`).then(r => r[0].v), sign = async (n, a, duty, ok = true, note = '') => { await db.me(n); return (await db.q(`select hospital.approval_sign('${ZM}', $1, $2, $3, $4, '${id(n)}') v`, [a, duty, ok, note]))[0].v; };
  await db.give(21, 'head_a', 'head_b'); await db.give(22, 'head_b'); let a = await ask(21);
  await assert.rejects(() => sign(21, a, 'head_a'), /من سجَّله/); await assert.rejects(() => sign(24, a, 'head_a'), /اختصاصك/); assert.equal(await sign(22, a, 'head_a'), 'waiting'); await assert.rejects(() => sign(22, a, 'head_b'), /شخص واحد/); await assert.rejects(() => sign(1, a, 'head_a'), /من قبل/);
  let j = (await db.q(`select hospital.approval_json('${a}') v`))[0].v; assert.deepEqual(j.steps.map(s => [s.name, s.state, s.by, s.can]), [['مدير أ', 'approved', 'موظف تجريبي 22', false], ['مدير ب', 'waiting', null, true]]);
  await assert.rejects(() => db.query(`update hospital.approval_steps set state = 'approved', by_id = '${id(22)}', at = now() where approval_id = '${a}' and step = 2`), /approval_steps_one_person/, 'whoever writes');
  assert.equal(await sign(23, a, 'head_b'), 'approved'); await assert.rejects(() => sign(7, a, 'head_b'), /انتهت/);
  a = await ask(1); await assert.rejects(() => sign(1, a, 'head_a'), /من سجَّله/, 'the super admin too'); await assert.rejects(() => sign(22, a, 'head_a', false), /سبب الرفض/); assert.equal(await sign(22, a, 'head_a', false, 'سبب تجريبي'), 'rejected');
  // notices: to the duty only, until closed
  await db.q(`select hospital.notify('${ZM}', 'trial', 'head_b', 'عنوان', 'نص', true)`); await db.me(24); assert.deepEqual((await db.rpc('hospital_home', {}))[0].notices, []); await db.me(23); h = await db.rpc('hospital_home', {}); assert.equal(h[0].notices[0].title, 'عنوان');
  await db.me(24); await assert.rejects(() => db.rpc('hospital_notice_seen', { p_branch: ZM, p_id: h[0].notices[0].id }), no); await db.me(23); assert.deepEqual(await db.rpc('hospital_notice_seen', { p_branch: ZM, p_id: h[0].notices[0].id }), []); await db.me(22); assert.equal((await db.rpc('hospital_home', {}))[0].notices.length, 1, 'closed for him only');
  // numbers, rooms, the end of a duty and of a service
  assert.deepEqual((await db.q(`select hospital.next_no('${ZM}', 'k', 'خ-') a, hospital.next_no('${ZM}', 'k', 'خ-') b`))[0], { a: 'خ-0001', b: 'خ-0002' });
  assert.equal((await db.q(`select * from hospital.stay_places('${ZM}')`)).length, 40); await db.exec(`insert into inpatient.rooms(branch_id, unit_id, name) select branch_id, id, 'غرفة 101' from inpatient.units where code = 'ward'; update inpatient.beds set room_id = (select id from inpatient.rooms) where name in ('سرير 1', 'سرير 2') and unit_id = (select id from inpatient.units where code = 'ward')`);
  const places = await db.q(`select * from hospital.stay_places('${ZM}') order by sort`); assert.equal(places.length, 39); assert.equal(places[0].name, 'غرفة 101');
  await db.me(1); b = await db.rpc('hospital_admin', { p_branch: ZM }); await db.admin('unassign', { id: b.duties_all.find(d => d.code === 'worker').people[0].id }); await db.admin('service', { service: 'trial', on: false }); await db.me(22); await assert.rejects(() => access(null), no); assert.deepEqual(await db.rpc('hospital_home', {}), []);
  await assert.rejects(() => db.exec(rollback(F)), /الخدمات الأول/); await db.exec('rollback');
  const n = await dry(F, 'tests/hospital-base-live-rollback.sql', assert, '0');
  console.log('hospital-base-sql: ok · live dry-run rows ' + n); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
