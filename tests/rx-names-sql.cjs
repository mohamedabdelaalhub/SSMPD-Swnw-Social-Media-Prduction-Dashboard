// ci:fast
// 20270103710000 on PGlite with the real prescription functions: names only, from what the doctors typed; the manager approves, corrects, hides, adds; off by default; rights; no prescription changes.
const assert = require('node:assert/strict'), { makeForm, U, P, read } = require('./helpers/rx-form-db.cjs'), { livePatientGuards } = require('./helpers/live-patient-guards.cjs');
const MIG = 'supabase/migrations/20270103710000_rx_medicine_names.sql', RB = 'supabase/rollbacks/20270103710000_rx_medicine_names.rollback.sql';
(async () => {
  const h = await makeForm(), { db, root, as, q } = h; await livePatientGuards(db);
  let n = 0; const drug = name => ({ id: '77000000-0000-4000-8000-' + String(++n).padStart(12, '0'), kind: 'drug', name, manual: true, dose: 'جرعة سرية', freq: 'prn', note: 'ملاحظة سرية' });
  const rx = async (...names) => { await root(); await q("insert into public.patient_prescriptions(patient_id, doctor_name, rx_free_text, lines) values ($1,'طبيب تجربة أ','',$2)", [P.one, JSON.stringify(names.map(drug).concat({ ...drug('تمرين تجربة'), kind: 'exercise', freq: 'd1' }))]); };
  await rx('Demo Drug A 500 mg', 'دواء تجريبي أ'); await rx('demo drug a  ٥٠٠mg'); await rx('Demo Drug A 500 mg'); await rx('Demo Drug A 250 mg', 'Dmo Drug B');
  await root(); await q("insert into public.patient_prescriptions(patient_id, doctor_name, rx_text) values ($1,'طبيب تجربة أ','نص قديم Demo Drug Old')", [P.two]);
  const all = async () => { await root(); return (await q('select md5(string_agg(x::text, $1 order by x.id)) m from public.patient_prescriptions x', ['|']))[0].m; }, m0 = await all(); await db.exec(read(MIG)); await assert.rejects(db.exec(read(MIG)), /تم تطبيق/); await db.exec('rollback');
  const op = async (u, a, p = {}) => { await as(u); return (await q('select public.rx_drug_names_op($1,$2) v', [a, JSON.stringify(p)]))[0].v; }, no = (f, re) => assert.rejects(f, re), B = U.arch;

  for (const [a, b] of [['Demo Drug A 500 mg', 'demo  drug a 500MG'], ['دواء ٥ مجم', 'دواء 5مجم'], ['أقراص', 'اقراص']]) { await root(); const r = (await q('select public.rx_name_key($1) a, public.rx_name_key($2) b', [a, b]))[0]; assert.equal(r.a, r.b); }
  await root(); assert.notEqual(...Object.values((await q("select public.rx_name_key('Demo 2.5 mg') a, public.rx_name_key('Demo 25 mg') b"))[0]), 'another strength is another name');
  // off: nobody gets a name; only the manager reviews
  assert.deepEqual(await op(U.today, 'suggest'), { on: false, items: [] }); for (const a of ['review', 'approve', 'hide', 'undo', 'add', 'switch']) await no(() => op(U.today, a, { key: 'x', name: 'xx', on: true }), /للمدير العام/);
  let r = await op(B, 'review'); assert.deepEqual(r.waiting.map(x => [x.name, x.count]), [['Demo Drug A 500 mg', 3], ['Demo Drug A 250 mg', 1], ['Dmo Drug B', 1], ['دواء تجريبي أ', 1]]); assert.doesNotMatch(JSON.stringify(r), /سرية|طبيب|مريض|تمرين|Old|patient/, 'a name and a number, nothing else');
  // approve, correct, hide
  const key = s => r.waiting.find(x => x.name === s).key; await op(B, 'approve', { key: key('Demo Drug A 500 mg'), name: 'Demo Drug A 500 mg', name_ar: 'دواء تجريبي أ', form: 'أقراص' }); await op(B, 'approve', { key: key('Dmo Drug B'), name: 'Demo Drug B' }); await op(B, 'hide', { key: key('دواء تجريبي أ'), name: 'دواء تجريبي أ' }); await op(B, 'add', { name: 'Demo Drug C' });
  await no(() => op(B, 'approve', { key: 'x', name: ' ' }), /اكتب اسم/); await no(() => op(B, 'approve', { name: 'Demo' }), /غير موجود/); await no(() => op(B, 'hide', {}), /غير موجود/); await no(() => op(B, 'switch', {}), /حدّد/); await no(() => op(B, 'x'), /غير معروف/);
  assert.deepEqual((await op(B, 'review')).waiting.map(x => x.name), ['Demo Drug A 250 mg']); assert.deepEqual((await op(U.today, 'suggest')).items, [], 'still off'); await op(B, 'switch', { on: true });
  assert.deepEqual((await op(U.today, 'suggest')).items, [{ name: 'Demo Drug A 500 mg', name_ar: 'دواء تجريبي أ', form: 'أقراص' }, { name: 'Demo Drug B', name_ar: '', form: '' }, { name: 'Demo Drug C', name_ar: '', form: '' }]);
  await rx('Demo Drug B', 'dmo drug b', 'Demo Drug C'); assert.equal((await op(B, 'review')).waiting.length, 1, 'the corrected and the wrong spelling are not asked about again'); await op(B, 'add', { name: 'demo drug  b' }); assert.equal((await op(U.today, 'suggest')).items.length, 3, 'one name once');
  await op(B, 'undo', { key: 'dmo drug b' }); await op(B, 'hide', { key: 'demo drug c', name: 'Demo Drug C' }); assert.deepEqual((await op(U.today, 'suggest')).items.map(x => x.name), ['Demo Drug A 500 mg', 'demo drug b']); assert.ok((await op(B, 'review')).waiting.some(x => x.key === 'dmo drug b'));
  // rights
  await as(U.today); for (const t of ['rx_drug_names', 'rx_drug_names_settings']) await no(() => db.query('select 1 from public.' + t), /permission denied/); await no(() => db.query("select public.rx_name_key('x')"), /permission denied/); await root(); await db.exec('set role anon'); await no(() => db.query("select public.rx_drug_names_op('suggest')"), /permission denied/);
  await root(); await q('update public.t_flags set ai=true where admin_id=(select id from public.admins where user_id=$1)', [B]); await no(() => op(B, 'suggest'), /سجّل/); await root(); await q('update public.t_flags set ai=false'); await as(U.sup); await no(() => db.query("select public.rx_drug_names_op('review')"), /للمدير/);
  await root(); await q("delete from public.patient_prescriptions where rx_text like '%dmo drug b%'"); assert.equal(await all(), m0, 'no prescription was changed');
  await db.exec(read(RB)); await db.exec(read(RB)); await db.exec(read(MIG)); assert.deepEqual(await op(U.today, 'suggest'), { on: false, items: [] });
  console.log('rx-names-sql: ok'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 3).join('\n')); process.exit(1); });
