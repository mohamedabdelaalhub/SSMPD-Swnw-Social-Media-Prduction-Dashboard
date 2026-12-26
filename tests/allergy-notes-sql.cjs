// ci:fast
// 20261224320000 on PGlite, as real roles: one drug-allergy state (old names mapped, every box ticked = review, «none» only when asked), recording it (who, audit, confirm,
// nothing hidden afterwards), the past notes of the doctor's sheet, the addendum, «إنهاء الكشف» with the note in one transaction, and the rollback.
const assert = require('node:assert/strict'), { makeAllergy, U, P, AP, id, read, WS, MIG, RB } = require('./helpers/allergy-db.cjs');
(async () => {
  const h = await makeAllergy({ bare: true }), { db, q, as, root, refused } = h;
  await root(); const profile = async (p, cc) => { await root(); await q(`insert into public.patient_medical_profile values ($1,$2) on conflict (patient_id) do update set chronic_conditions=excluded.chronic_conditions`, [p, JSON.stringify(cc)]); };
  const OLD = 'حساسية من الادوية', y = (name, medication) => ({ name, has: true, medication: medication || '' }), ALL = [y('التدخين'), y('الضغط'), y('السكر'), y('الغدة الدرقية'), y('أمراض الكلي'), y('أورام'), y(OLD)];
  // ---- the finding itself, before the change
  await profile(P.one, [y(OLD)]); await as(U.today); assert.deepEqual((await q(`select public.rx_form_context($1) v`, [P.one]))[0].v.allergies, [], 'M1: a marked file reads as nothing'); 
  const day0 = async (a, p) => (await q(`select public.doctor_day($1,$2) v`, [a, JSON.stringify(p)]))[0].v;
  { const r = await day0('patient', { appointment_id: AP.now }); assert.ok(r.chronic.includes(OLD), 'M1: shown among chronic diseases'); assert.ok(!('past_notes' in r), 'M3'); }
  await root(); await db.exec(read(MIG)); await assert.rejects(db.exec(read(MIG)), /تم تطبيق/); await db.exec('rollback').catch(() => {});

  const state = async (u, p = P.one) => { await as(u); return (await q(`select public.patient_allergy_state($1) v`, [p]))[0].v; };
  const rec = async (u, p, s, d, c) => { await as(u); return (await q(`select public.patient_allergy_record($1,$2,$3,$4) v`, [p, s, d ?? null, !!c]))[0].v; };
  const flag = async (u, set) => { await root(); await db.query(`update public.t_flags set ${set} where admin_id=(select id from public.admins where user_id=$1)`, [u]); };
  const triage = async (t, at = 'now()', w = WS) => { await root(); await db.query(`insert into clinic_reception.visit_triage(appointment_id, workspace_id, patient_id, allergies, updated_at) values (gen_random_uuid(),$1,$2,$3,${at})`, [w, id('9', 1), t]); };
  const clear = async () => { await root(); await db.exec(`delete from clinic_reception.visit_triage; delete from public.patient_allergy_records; delete from public.patient_medical_profile`); };
  const says = async (st, re, why) => { const a = await state(U.today); assert.equal(a.state, st, why || st); assert.match(a.text, re, why); return a; };

  // ---- the words
  await root(); for (const [n, k] of [['drug_allergies', 'drug'], [OLD, 'drug'], ['حساسيّة من الأدوية', 'drug'], ['حساسية الأدوية', 'drug'], ['حساسية من البنسلين', 'other'], ['حساسية صدر', null], ['السكر', null], [null, null]]) assert.equal((await q('select public.allergy_key($1) v', [n]))[0].v, k, n);
  for (const [n, v] of [['لا يوجد', true], ['لا توجد حساسية', true], ['مفيش', true], ['لا يوجد أي حساسية من الأدوية.', true], ['NKDA', true], ['لا يوجد غير البنسلين', false], ['بنسلين', false], ['', false], [null, false], ['نعم', false]]) assert.equal((await q('select public.allergy_none($1) v', [n]))[0].v, v, String(n));

  // ---- the states
  { const a = await says('marked', /بدون اسم الدواء\. اسأل المريض/); assert.equal(a.text_file, 'متعلّم عليه حساسية أدوية — اسأل المريض'); assert.deepEqual(a.file_names, [OLD]); assert.equal(a.can_record, true); }
  await clear(); { const a = await says('not_asked', /لم يُسأل/); assert.equal(a.text_file, 'ما اتسألش'); assert.doesNotMatch(a.text + a.text_file, /لا توجد|مفيش/); }
  await profile(P.one, [{ name: 'drug_allergies', has: false }, y('السكر')]); await says('not_asked', /لم يُسأل/, 'an empty box is not an answer');
  await profile(P.one, {}); await says('not_asked', /لم يُسأل/, 'a profile that is not a list');
  await profile(P.one, ALL); { const a = await says('review', /تحتاج إلى مراجعة/); assert.match(a.text_file, /^محتاج مراجعة/); assert.equal(a.marked, true); }
  await profile(P.one, ALL.slice(1)); await says('marked', /اسأل المريض/, 'six ticked are not «every box»');
  await profile(P.one, [...ALL.slice(0, 6), y(OLD, 'دواء تجريبي د')]); { const a = await says('known', /^مسجَّل: دواء تجريبي د$/); assert.equal(a.review, true, 'the name shows and the file still says review'); }
  await profile(P.one, [y('drug_allergies', 'دواء تجريبي د'), y('حساسية من اللاتكس')]); assert.match((await state(U.today)).text, /^مسجَّل: (دواء تجريبي د، حساسية من اللاتكس|حساسية من اللاتكس، دواء تجريبي د)$/);
  await profile(P.one, [y(OLD, 'لا يوجد')]); await says('marked', /اسأل المريض/, 'a ticked box that says «none» is still a question');
  await clear(); await triage('بنسلين', `now()-interval '9 day'`); await triage('', 'now()'); await says('known', /^مسجَّل: بنسلين$/, 'an empty later form hides nothing');
  await triage('لا يوجد'); await says('known', /بنسلين/, 'nor does a later «none»'); await triage('تدريب', 'now()', id('d', 2)); assert.doesNotMatch((await state(U.today)).text, /تدريب/);
  await clear(); await triage('لا يوجد'); { const a = await says('none', /سُئل المريض/); assert.equal(a.text_file, 'مفيش حساسية (اتسأل)'); assert.equal(a.none.from, 'triage'); } await profile(P.one, [y(OLD)]); await says('marked', /اسأل/);

  // ---- who reads, who records
  assert.equal((await state(U.leads)).can_record, false); assert.equal((await state(U.arch)).can_record, false); assert.equal((await state(U.doc)).can_record, true, 'the assigned doctor');
  for (const [u, p] of [[U.doc, P.two], [U.today, P.two], [id('a', 9), P.one]]) { await as(u); await refused(`select public.patient_allergy_state($1)`, [p], /لا يمكنك/); await refused(`select public.patient_allergy_record($1,'none')`, [p], /للطبيب المعالج/); }
  for (const u of [U.leads, U.arch, U.sup]) { await as(u); await refused(`select public.patient_allergy_record($1,'drug','x')`, [P.one], /للطبيب المعالج/); }
  await flag(U.today, 'ai=true'); await as(U.today); await refused(`select public.patient_allergy_state($1)`, [P.one], /لا يمكنك/); await flag(U.today, 'ai=false');
  await flag(U.arch, `scope='{${P.two}}'`); await as(U.arch); await refused(`select public.patient_allergy_state($1)`, [P.one], /لا يمكنك/); await flag(U.arch, 'scope=null');
  await root(); await db.exec('set role anon'); await refused(`select public.patient_allergy_state('${P.one}')`, [], /permission denied/); await refused(`select public.patient_allergy_record('${P.one}','none')`, [], /permission denied/);
  await as(U.today); for (const s of ['select public.patient_allergy_core($1)', 'select public.patient_allergy_can($1,\'read\')', 'select 1 from public.patient_allergy_records where patient_id=$1', 'select 1 from clinic_reception.doctor_past_notes($1)', 'select clinic_reception.doctor_day_before_notes(\'list\',null) where $1::uuid is not null', 'delete from public.patient_allergy_records where patient_id=$1']) await refused(s, [P.one], /permission denied/);

  // ---- recording
  await clear(); await as(U.today); for (const [s, d] of [['drug', '  '], ['drug', 'لا يوجد'], ['x', 'y'], [null, 'y']]) await refused(`select public.patient_allergy_record($1,$2,$3)`, [P.one, s, d], /اكتب اسم الدواء|اختر/); await refused(`select public.patient_allergy_record($1,'drug',$2)`, [P.one, 'x'.repeat(201)], /200/);
  await profile(P.one, ALL); const before = (await q(`select chronic_conditions v from public.patient_medical_profile where patient_id=$1`, [P.one]))[0].v;
  let a = await rec(U.today, P.one, 'none'); assert.equal(a.state, 'none', 'marked without a name: the doctor asked, so it is answered'); assert.deepEqual([a.none.by, a.none.from], ['طبيب تجربة أ', 'doctor']);
  assert.equal((await state(U.leads)).state, 'none', 'the same answer for every reader');
  await profile(P.one, [...ALL.slice(0, 6), y(OLD, 'دواء تجريبي س')]); assert.equal((await state(U.today)).text, 'مسجَّل: دواء تجريبي س', 'a name written after «none» comes back');
  a = await rec(U.today, P.one, 'none'); assert.deepEqual([a.state, a.confirm], ['known', ['دواء تجريبي س']], 'over a name: asks first, nothing written'); await root(); assert.equal((await q('select count(*)::int n from public.patient_allergy_records'))[0].n, 1);
  a = await rec(U.today, P.one, 'none', null, true); assert.equal(a.state, 'none'); assert.deepEqual(a.none.before, ['دواء تجريبي س'], 'what was there is still said');
  a = await rec(U.today, P.one, 'none'); assert.deepEqual([a.state, a.none.before], ['none', ['دواء تجريبي س']], 'asked again: nothing comes back by itself');
  a = await rec(U.doc, P.one, 'drug', ' Demo   Drug Z '); assert.equal(a.text, 'مسجَّل: Demo Drug Z'); assert.deepEqual([a.items[0].from, a.items[0].by], ['doctor', 'طبيب تجربة ب']); const n1 = async () => { await root(); return (await q('select count(*)::int n from public.patient_allergy_records'))[0].n; }, k = await n1();
  a = await rec(U.today, P.one, 'drug', 'demo drug z'); assert.equal(a.items.length, 1); assert.equal(await n1(), k, 'pressed twice: once');
  a = await rec(U.today, P.one, 'drug', 'Demo Drug Y'); assert.equal(a.items.length, 2);
  await triage('لاتكس', `now()+interval '1 minute'`); assert.match((await state(U.today)).text, /Demo Drug Y، Demo Drug Z، لاتكس/, 'a later pre-examination adds, never replaces');
  await root(); { const l = await q(`select state, drug, author_name, created_at from public.patient_allergy_records order by id`); assert.deepEqual(l.map(x => [x.state, x.drug, x.author_name]), [['none', null, 'طبيب تجربة أ'], ['none', null, 'طبيب تجربة أ'], ['none', null, 'طبيب تجربة أ'], ['drug', 'Demo Drug Z', 'طبيب تجربة ب'], ['drug', 'Demo Drug Y', 'طبيب تجربة أ']], 'the audit: every answer, its author, in order'); }
  await profile(P.one, ALL); assert.equal((await state(U.today)).review, false, 'a doctor answered: no review'); await root(); assert.deepEqual((await q(`select chronic_conditions v from public.patient_medical_profile where patient_id=$1`, [P.one]))[0].v, before, 'the old record itself is never touched');
  await root(); assert.ok((await q(`select 1 from pg_trigger where tgrelid='public.patient_allergy_records'::regclass and tgname='_ro_wall'`)).length && (await q(`select 1 from pg_trigger where tgrelid='clinic_reception.doctor_visit_note_addenda'::regclass and tgname='_ro_wall'`)).length, 'the read-only supervisor wall is on both tables');

  // ---- past notes
  const dd = async (u, act, p) => { await as(u); return (await q(`select public.doctor_day($1,$2) v`, [act, JSON.stringify(p)]))[0].v; }, bad = async (u, act, p, re) => { await as(u); return refused(`select public.doctor_day($1,$2)`, [act, JSON.stringify(p)], re); };
  let s = await dd(U.today, 'patient', { appointment_id: AP.now }); assert.deepEqual(s.past_notes.map(n => [n.appointment_id, n.note, n.diagnosis]), [[AP.old, 'ملاحظة قديمة', 'تشخيص قديم'], [AP.oldest, 'ملاحظة أقدم', '']], 'mine, newest first: not another doctor\'s note, not another patient\'s');
  assert.ok(s.chronic && s.visits.length === 3 && 'triage' in s, 'the rest of the sheet as before'); assert.ok((await dd(U.today, 'list', {})).rows);
  for (const u of [U.leads, U.arch, U.sup, U.doc]) for (const [act, x] of [['patient', {}], ['note_addendum', { note_appointment_id: AP.old, body: 'x', token: id('f', 9) }], ['done', { note: 'x' }]]) await bad(u, act, { appointment_id: AP.now, ...x }, /ليست من/);
  const tok = id('f', 1), add = x => ({ appointment_id: AP.now, note_appointment_id: AP.old, body: ' ملحق تجريبي ', token: tok, ...x });
  for (const [x, re] of [[{ note_appointment_id: AP.other }, /ليست من/], [{ note_appointment_id: AP.stranger }, /ليست من/], [{ note_appointment_id: AP.now }, /ليست من/], [{ body: ' ' }, /اكتب الملحق/], [{ body: 'x'.repeat(2001) }, /2000/], [{ token: null }, /ليست من/], [{ token: 'z' }, /غير صالح/]]) await bad(U.today, 'note_addendum', add(x), re);
  assert.equal((await dd(U.today, 'note_addendum', add())).ok, true); await dd(U.today, 'note_addendum', add());
  s = await dd(U.today, 'patient', { appointment_id: AP.now }); assert.equal(s.past_notes[0].note, 'ملاحظة قديمة', 'the old note is unchanged'); assert.deepEqual(s.past_notes[0].addenda.map(x => [x.body, x.by]), [['ملحق تجريبي', 'طبيب تجربة أ']], 'one dated addendum, also when sent twice');

  // ---- «إنهاء الكشف» with the note
  const now = async () => { await root(); return [(await q(`select note, diagnosis, revision from clinic_reception.doctor_visit_notes where appointment_id=$1`, [AP.now]))[0] || null, (await q('select count(*)::int n from public.t_journey'))[0].n]; };
  await root(); await db.exec(`insert into public.t_stop values ('فيه مستلزم ناقص')`); await bad(U.today, 'done', { appointment_id: AP.now, note: 'نص', diagnosis: '' }, /مستلزم/); assert.deepEqual(await now(), [null, 0], 'without «keep» (an older page): refused as a whole');
  // the doctor's sheet (keep, owner 2026-12-25): the end is refused → the text is saved, nothing is ended; no right or a refused note → nothing at all
  s = await dd(U.today, 'done', { appointment_id: AP.now, note: ' نص ', diagnosis: 'ت', keep: true }); assert.deepEqual([s.ended, s.note_saved, s.reason, s.closed], [false, true, 'فيه مستلزم ناقص', false]); assert.deepEqual(await now(), [{ note: 'نص', diagnosis: 'ت', revision: 1 }, 0]);
  s = await dd(U.today, 'done', { appointment_id: AP.now, note: 'نص', diagnosis: 'ت', keep: true }); assert.equal(s.ended, false); assert.deepEqual(await now(), [{ note: 'نص', diagnosis: 'ت', revision: 1 }, 0], 'pressed again: no second revision'); await root(); assert.equal((await q('select count(*)::int n from clinic_reception.doctor_visit_notes_log where appointment_id=$1', [AP.now]))[0].n, 1);
  s = await dd(U.today, 'done', { appointment_id: AP.now, keep: true }); assert.deepEqual([s.ended, 'note_saved' in s], [false, false]);
  for (const u of [U.leads, U.arch, U.sup, U.doc]) await bad(u, 'done', { appointment_id: AP.now, note: 'x', keep: true }, /ليست من/); await bad(U.today, 'done', { appointment_id: AP.old, note: 'x', keep: true }, /ليست من/); await bad(U.today, 'done', { appointment_id: AP.now, note: 'x', diagnosis: 'ت', diagnosis_icd_code: '!!', keep: true }, /ICD/); assert.deepEqual(await now(), [{ note: 'نص', diagnosis: 'ت', revision: 1 }, 0]);
  await root(); await db.exec("update public.t_stop set why = 'deadlock detected'"); s = await dd(U.today, 'done', { appointment_id: AP.now, keep: true }); assert.equal(s.reason, null, 'a technical text is not shown to the doctor');
  await root(); await q(`insert into clinic_reception.visits(id, appointment_id, status) values ($1,$2,'completed')`, [id('c', 77), AP.now]); s = await dd(U.today, 'done', { appointment_id: AP.now, keep: true }); assert.equal(s.closed, true); await root(); await q('delete from clinic_reception.visits where id=$1', [id('c', 77)]);
  await db.exec('delete from public.t_stop'); s = await dd(U.today, 'done', { appointment_id: AP.now, note: 'نص', diagnosis: 'ت', keep: true }); assert.ok(s.ok && s.ended !== false && s.note_saved); assert.deepEqual(await now(), [{ note: 'نص', diagnosis: 'ت', revision: 1 }, 1], 'after the service: ended once, the note as it was');
  await root(); await db.exec(`delete from public.t_journey; delete from clinic_reception.doctor_visit_notes_log where appointment_id='${AP.now}'; delete from clinic_reception.doctor_visit_notes where appointment_id='${AP.now}'`);
  await root(); await db.exec('delete from public.t_stop'); await bad(U.today, 'done', { appointment_id: AP.now, note: 'نص', diagnosis: 'ت', diagnosis_icd_code: '!!' }, /ICD/); assert.deepEqual(await now(), [null, 0], 'the note is refused: the visit does not end');
  s = await dd(U.today, 'done', { appointment_id: AP.now, note: 'نص', diagnosis: 'ت' }); assert.equal(s.note_saved, true); assert.deepEqual(await now(), [{ note: 'نص', diagnosis: 'ت', revision: 1 }, 1], 'both');
  s = await dd(U.today, 'done', { appointment_id: AP.now }); assert.ok(!('note_saved' in s)); assert.equal((await now())[0].revision, 1, 'from the card: no note is touched');
  assert.equal((await dd(U.today, 'note_save', { appointment_id: AP.now, note: 'ن٢' })).revision, 2);

  // ---- rollback keeps patient data, and the file applies again over it
  await root(); await db.exec(read(RB)); await as(U.today); { const r = await day0('patient', { appointment_id: AP.now }); assert.ok(!('past_notes' in r) && r.chronic); } await root();
  assert.equal((await q(`select to_regprocedure('public.patient_allergy_state(uuid)') r`))[0].r, null); assert.equal(await n1(), k + 1); await db.exec(read(MIG)); assert.match((await state(U.today)).text, /Demo Drug Z/);
  await root(); await db.exec('delete from public.patient_allergy_records; delete from clinic_reception.doctor_visit_note_addenda'); await db.exec(read(RB)); assert.deepEqual((await q(`select to_regclass('public.patient_allergy_records') a, to_regclass('clinic_reception.doctor_visit_note_addenda') b`))[0], { a: null, b: null });
  console.log('allergy-notes-sql: ok'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 3).join('\n')); process.exit(1); });
