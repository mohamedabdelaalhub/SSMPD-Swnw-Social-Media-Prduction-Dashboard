// ci:fast
// 20261230310000 on PGlite: no range → no judgement; ranges by age and sex entered by the lab manager with history; what counts as critical; the notice before approval;
// two different people; a returned result; a correction as a new version; nothing approved can change, whoever writes; the way back. Every number here is invented for the test.
const assert = require('node:assert/strict');
const { boot, scene, common, outside, PARTS, ZM, id } = require('./helpers/lab-rad-db.cjs');
(async () => {
  const db = await boot({ parts: 1 }), before = await outside(db);
  await db.up(1); await assert.rejects(() => db.up(1), /من قبل/); await db.exec('rollback'); assert.equal(await outside(db), before); await db.down(1); assert.equal(await outside(db), before); await db.up(1);
  await scene(db); assert.equal((await common(db, assert)).doors, 10);
  for (const t of ['analytes', 'ranges', 'results']) assert.equal((await db.q(`select count(*)::int n from lab_rad.${t}`))[0].n, 0, t + ' starts empty: no range or unit comes with the module');
  const T = db.test['F-002'], R = (a, p) => db.rpc('lab_rad_ranges', { p_branch: ZM, p_action: a, p: { test_id: T, ...p } }), act = (a, p) => db.rpc('lab_rad_result_act', { p_branch: ZM, p_action: a, p }), D = db.device['جهاز تجريبي 1'];
  const get = (v, i) => v.orders.find(o => o.id === i);
  // only the lab manager enters indicators, units and ranges
  for (const who of ['tech1', 'owner', 'radDoctor']) { await db.as(who); await assert.rejects(() => R('analyte', { name: 'م', kind: 'number' }), e => e.code === '42501', who); }
  await db.as('manager'); let v = await R('analyte', { name: 'مؤشر تجريبي 1', kind: 'number', unit: 'وحدة تجريبية' }); const A = v.analytes[0].id;
  await assert.rejects(() => R('analyte', { name: 'مؤشر تجريبي 1', kind: 'number' }), /بالفعل/); v = await R('analyte', { name: 'مؤشر تجريبي 2', kind: 'text' }); const B = v.analytes.find(x => x.kind === 'text').id;
  // no range yet: the value is kept and says so, no flag, and it can be approved by someone else
  const one = await db.received(1, 'F-002'), val = (a, b = 'سلبي') => [{ analyte_id: A, value: a }, { analyte_id: B, value: b }];
  await assert.rejects(() => act('enter', { id: one, values: val('15') }), /اختر الجهاز/); await assert.rejects(() => act('enter', { id: one, device_id: D, values: val('') }), /أدخل قيمة «مؤشر تجريبي 1»/); await assert.rejects(() => act('enter', { id: one, device_id: D, values: val('خمسة') }), /بالأرقام/);
  await assert.rejects(() => act('enter', { id: one, device_id: D, values: [{ analyte_id: A, skip: true }, { analyte_id: B, skip: true }] }), /قيمة واحدة/);
  v = get(await act('enter', { id: one, device_id: D, values: val('15') }), one); assert.deepEqual(v.result.values.map(x => [x.flag, x.low, x.unit]), [['none', null, 'وحدة تجريبية'], ['text', null, '']]); assert.equal(v.status, 'entered');
  await assert.rejects(() => act('approve', { result_id: v.result.id }), e => e.code === '42501', 'a technician does not approve');
  // the maker is never the checker, even with both duties; and the database refuses it too
  await db.q(`insert into lab_rad.staff(branch_id, admin_id, duty, added_by) values ('${ZM}', '${db.id('deputy')}', 'lab_tech', '${db.id('deputy')}')`); await db.as('deputy'); v = get(await act('enter', { id: one, device_id: D, values: val('16') }), one); await assert.rejects(() => act('approve', { result_id: v.result.id }), /لا يعتمدها/, 'nor the deputy'); await db.q(`delete from lab_rad.staff where admin_id = '${db.id('deputy')}' and duty = 'lab_tech'`);
  await db.as('manager'); v = get(await act('enter', { id: one, device_id: D, values: val('16') }), one); await assert.rejects(() => act('approve', { result_id: v.result.id }), /لا يعتمدها/);
  await assert.rejects(() => db.query(`update lab_rad.results set state = 'approved', approved_by = entered_by, approved_at = now() where id = '${v.result.id}'`), /violates check/);
  assert.equal((await db.q(`select count(*)::int n from lab_rad.results where order_id = '${one}'`))[0].n, 3, 'the earlier entries are kept as replaced');
  // ranges: order of the limits, overlap, history
  const all = { analyte_id: A, sex: 'any', low: '10', high: '20', crit_low: '5', crit_high: '50' };
  for (const bad of [{ low: '20', high: '10' }, { crit_low: '12' }, { crit_high: '15' }, { sex: '' }, { low: '', high: '', crit_low: '', crit_high: '' }]) await assert.rejects(() => R('range', { ...all, ...bad }), /راجع النوع/);
  await assert.rejects(() => R('range', { ...all, low: 'عشرة' }), /بالأرقام/); await assert.rejects(() => R('range', { ...all, from: '5' }), /وحدة السن/);
  await R('range', { ...all, from: '18', from_unit: 'year' }); await assert.rejects(() => R('range', { ...all, sex: 'male', from: '30', from_unit: 'year' }), /مدى سارٍ/);
  // a range entered after the value: the value must be saved again before approval
  await db.as('manager2'); await assert.rejects(() => act('approve', { result_id: v.result.id }), /تغيّر المدى/); await assert.rejects(() => act('return', { result_id: v.result.id }), /سبب الإرجاع/);
  v = get(await act('return', { result_id: v.result.id, reason: 'سُجّل المدى بعد الإدخال' }), one); assert.deepEqual([v.status, v.result, v.returned.return_reason], ['received', null, 'سُجّل المدى بعد الإدخال']);
  // the judgement, value by value
  await db.as('tech1'); const flag = async x => get(await act('enter', { id: one, device_id: D, values: val(x) }), one).result.values[0].flag;
  for (const [x, f] of [['10', 'normal'], ['20', 'normal'], ['15.5', 'normal'], ['9.9', 'low'], ['20.1', 'high'], ['5', 'critical'], ['4', 'critical'], ['50', 'critical'], ['90', 'critical'], ['<5', 'critical'], ['<8', 'unsure'], ['>50', 'critical'], ['>30', 'unsure']]) assert.equal(await flag(x), f, x);
  // a critical value: no approval before the notice
  v = get(await act('enter', { id: one, device_id: D, values: val('90') }), one); const crit = v.result.values[0].id; await db.as('manager'); await assert.rejects(() => act('approve', { result_id: v.result.id }), /توثيق تبليغ/);
  await db.as('tech1'); const now = (await db.q(`select to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI') t, to_char(now() at time zone 'Africa/Cairo' + interval '1 hour', 'YYYY-MM-DD"T"HH24:MI') f, to_char(now() at time zone 'Africa/Cairo' - interval '1 day', 'YYYY-MM-DD"T"HH24:MI') y`))[0];
  const N = { value_id: crit, told_name: 'د. تجريبي 1', told_role: 'doctor', told_at: now.t, method: 'phone', read_back: true };
  for (const [bad, m] of [[{ told_name: '' }, /اسم/], [{ told_role: '' }, /صفته/], [{ method: '' }, /طريقة/], [{ read_back: null }, /أعاد قراءة/], [{ told_at: '' }, /وقت التبليغ/], [{ told_at: now.f }, /لم يأتِ/], [{ told_at: now.y }, /قبل استلام/], [{ value_id: v.result.values[1].id }, /ليست حرجة/]]) await assert.rejects(() => act('notice', { ...N, ...bad }), m);
  v = get(await act('notice', N), one); assert.deepEqual([v.result.values[0].notice.told_name, v.result.values[0].notice.told_by, v.result.values[0].notice.read_back], ['د. تجريبي 1', 'فني تجريبي 1', true]); await assert.rejects(() => act('notice', N), /من قبل/);
  // the deputy on duty at night: he signs and returns, he never signs what he entered, and the ranges stay with the lab manager
  await db.as('deputy'); await assert.rejects(() => act('enter', { id: one }), e => e.code === '42501'); await assert.rejects(() => db.rpc('lab_rad_ranges', { p_branch: ZM, p_action: 'analyte', p: {} }), e => e.code === '42501'); await db.exec('begin'); assert.equal(get(await act('approve', { result_id: v.result.id }), one).approved[0].approved_by, 'نائب معمل تجريبي'); await db.exec('rollback');
  await db.as('manager'); v = get(await act('approve', { result_id: v.result.id, note: '' }), one); assert.equal(v.status, 'approved'); assert.deepEqual([v.approved[0].version, v.approved[0].entered_by, v.approved[0].approved_by], [1, 'فني تجريبي 1', 'مدير معمل تجريبي 1']); const first = v.approved[0].id;
  // approved = closed for ever, whoever writes
  for (const q of [`update lab_rad.results set note = 'x' where id = '${first}'`, `delete from lab_rad.results where id = '${first}'`, `update lab_rad.result_values set value = 15 where id = ${crit}`, `delete from lab_rad.result_values where id = ${crit}`, `insert into lab_rad.result_values(branch_id, result_id, analyte_id, unit, flag) values ('${ZM}', '${first}', ${B}, '', 'skipped')`, `update lab_rad.critical_notices set told_name = 'آخر'`, `delete from lab_rad.critical_notices`]) await assert.rejects(() => db.query(q), /لا يُعدَّل|لا تُعدَّل|لا يُحذف/, q);
  await db.as('tech1'); await assert.rejects(() => act('age', { id: one, age_value: 5, age_unit: 'day', sex: 'male' }), /بعد الاعتماد/);
  // the correction: a reason, a new version, the old one still there
  await assert.rejects(() => act('enter', { id: one, device_id: D, values: val('14') }), /سبب التصحيح/); v = get(await act('enter', { id: one, device_id: D, values: val('14'), reason: 'خطأ في نقل القيمة' }), one); assert.deepEqual([v.status, v.result.version, v.approved.length], ['entered', 2, 1]);
  await db.as('manager2'); v = get(await act('approve', { result_id: v.result.id }), one); assert.deepEqual(v.approved.map(x => [x.version, x.values[0].value, x.reason]), [[2, 14, 'خطأ في نقل القيمة'], [1, 90, '']]);
  // age and sex decide the range; an age the ranges do not surely cover gets none
  await db.as('manager'); await R('range', { ...all, sex: 'any', from: '', to: '28', to_unit: 'day', low: '100', high: '200', crit_low: '', crit_high: '' }); await R('range', { ...all, sex: 'female', from: '28', from_unit: 'day', to: '18', to_unit: 'year', low: '30', high: '40', crit_low: '', crit_high: '' });
  const two = await db.received(2, 'F-002', { age_value: 5, age_unit: 'day', sex: 'male' }), low = async () => get(await act('enter', { id: two, device_id: D, values: val('150') }), two).result.values[0].low, age = p => act('age', { id: two, ...p });
  assert.equal(await low(), 100); await age({ age_value: 0, age_unit: 'year', sex: 'male' }); assert.equal(await low(), null, '«less than a year» may be 5 days or 5 months: no range'); await age({ age_value: 3, age_unit: 'month', sex: 'female' }); assert.equal(await low(), 30); await age({ age_value: 3, age_unit: 'month', sex: 'male' }); assert.equal(await low(), null); await age({ age_value: 17, age_unit: 'year', sex: 'female' }); assert.equal(await low(), 30); await age({ age_value: 18, age_unit: 'year', sex: 'female' }); assert.equal(await low(), 10);
  // changing a range ends the old one with a reason; it is never edited; stopping an indicator ends its ranges
  await db.as('manager'); v = (await R('view')).analytes.find(x => x.id === A); assert.equal(v.ranges.length, 3); const old = v.ranges.find(x => x.low === 10); await assert.rejects(() => R('range', { ...all, range_id: old.id, from: '18', from_unit: 'year', high: '25' }), /سبب التغيير/);
  v = (await R('range', { ...all, range_id: old.id, from: '18', from_unit: 'year', high: '25', reason: 'جهاز جديد' })).analytes.find(x => x.id === A); assert.equal(v.ranges.length, 4); assert.deepEqual(v.ranges.filter(x => x.ended_at).map(x => [x.high, x.end_reason, x.ended_by]), [[20, 'جهاز جديد', 'مدير معمل تجريبي 1']]); await assert.rejects(() => db.query(`update lab_rad.ranges set high = 30 where ended_at is null`), /لا يُعدَّل/);
  v = (await R('analyte_stop', { analyte_id: B, reason: 'لم يعد مطلوبًا' })).analytes; assert.equal(v.find(x => x.id === B).active, false);
  // a sample is not rejected once a result is entered; an order not received has no result
  await db.as('tech1'); await assert.rejects(() => db.sample('reject', { id: two, reason: 'label', redo: true }), /بعد إدخال النتيجة/); const three = await db.order(3, 'F-002'); await assert.rejects(() => act('enter', { id: three, values: [] }), /لم تُستلم/);
  const four = await db.received(4, 'F-003'); await assert.rejects(() => act('enter', { id: four, device_id: D, values: [] }), /لا توجد مؤشرات/);
  await db.q('update lab_rad.orders set is_test = false'); await assert.rejects(() => db.down(1), /حقيقية/); await db.exec('rollback'); await db.q('update lab_rad.orders set is_test = true'); await db.down(1); await db.down(0); assert.equal((await db.q(`select to_regnamespace('lab_rad') n`))[0].n, null);
  console.log('lab-rad-results-sql: ok'); process.exit(0);
})().catch(e => { console.error(e.message, (e.stack || '').split('\n').filter(l => /tests/.test(l)).slice(0, 4).join('\n')); process.exit(1); });
