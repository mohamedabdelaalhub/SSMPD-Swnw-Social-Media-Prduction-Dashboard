// 20261227170000_medical_file_history on the REAL schema (tests/helpers/medfile-db.cjs): who / when / old / new / reason, a delete that loses nothing, who may read it — one case per role — without
// 20261227160000 (who reads the file) and, when it is in the folder, with it. Then the write cost, and the rollback. Invented rows only.
const assert = require('node:assert/strict'), fs = require('node:fs'), { base, seed, api, appt, aid, id, P, read } = require('./helpers/medfile-db.cjs');
const MIG = 'supabase/migrations/20261227170000_medical_file_history.sql', RB = 'supabase/rollbacks/20261227170000_medical_file_history.rollback.sql', ACCESS = 'supabase/migrations/20261227160000_medical_file_access.sql';
const TABLES = ['patient_medical_profile', 'patient_visits', 'patient_visit_medications', 'patient_medical_reports', 'patient_echo_reports', 'patient_dental_reports', 'patient_physio_reports', 'patient_prescriptions', 'patient_lab_requests', 'patient_radiology_requests',
  'patient_nutrition_visits', 'patient_speech_profiles', 'patient_speech_sessions', 'patient_psychology_profiles', 'patient_psychology_sessions', 'patient_development_assessments', 'patient_files', 'patient_allergy_records'];
(async () => {
  const db = await base('20261227160000'); await seed(db); const { as, q, val, err } = api(db);
  await appt(db, 'one', 1); await appt(db, 'one', 4);
  const speed = async (t = 'q') => { const a = performance.now();
    await db.exec(`insert into public.patient_visits(patient_id, visit_date, complaint, medications) select '${P.two}', now(), 'شكوى ' || g, 'دواء ' || g from generate_series(1, 2000) g; update public.patient_visits set complaint = complaint || ' ${t}' where patient_id = '${P.two}'`); return performance.now() - a; };
  // before: a change and a delete leave nothing behind
  assert.equal(await val(`select to_regclass('public.medical_history')`), null);
  assert.match(await err('archive', `delete from public.patient_speech_sessions where patient_id = '${P.one}'`), /^ok 1$/);
  await speed('warm'); const plain = Math.min(await speed('a'), await speed('b'), await speed('c')); await db.exec(`delete from public.patient_visits where complaint like 'شكوى%'`);
  const pols = () => q(`select tablename, policyname, cmd, roles::text r, qual, with_check from pg_policies where schemaname = 'public' order by 1, 2`), grants = () => q(`select table_name, grantee, privilege_type from information_schema.role_table_grants where table_schema = 'public' and table_name like 'patient%' order by 1, 2, 3`);
  const polWas = await pols(), grantWas = await grants(), trigWas = await q(`select tgrelid::regclass::text t, tgname from pg_trigger where not tgisinternal and tgname <> '_ro_wall' order by 1, 2`);

  await db.exec(read(MIG)); assert.deepEqual((await pols()).filter(p => p.tablename !== 'medical_history'), polWas, 'no policy moved'); assert.deepEqual(await grants(), grantWas, 'no grant moved');
  const last = async (n = 1) => q(`select actor, tbl, row_id, patient_id, op, before, after, reason from public.medical_history order by id desc limit ${n}`), total = async () => Number(await val('select count(*) from public.medical_history'));
  // a change: only the changed fields, by whom
  await as('archive', () => db.exec(`update public.patient_medical_profile set chronic_conditions = '[{"name":"diabetes","has":true}]', updated_by = '${aid('archive')}', updated_at = now() where patient_id = '${P.one}'`));
  let [h] = await last(); assert.deepEqual([h.actor, h.tbl, h.patient_id, h.op, h.before, h.after], [aid('archive'), 'patient_medical_profile', P.one, 'change', { chronic_conditions: [] }, { chronic_conditions: [{ name: 'diabetes', has: true }] }]);
  let n = await total(); await as('archive', () => db.exec(`update public.patient_medical_profile set updated_at = now(), chronic_conditions = chronic_conditions where patient_id = '${P.one}'; update public.patient_visits set follow_up_status = 'attended' where patient_id = '${P.one}'`)); assert.equal(await total(), n, 'a save that changes nothing, and the follow-up status, write nothing');
  // an upsert, the way the screen saves the profile
  await as('archive', () => db.exec(`insert into public.patient_psychology_profiles(patient_id, treatment_goal) values ('${P.one}', 'هدف') on conflict (patient_id) do update set treatment_goal = excluded.treatment_goal`)); [h] = await last(); assert.deepEqual([h.op, h.before, h.after], ['change', { treatment_goal: null }, { treatment_goal: 'هدف' }]);
  // an addition: who and when, no copy
  await as('archive', () => db.exec(`insert into public.patient_visits(patient_id, visit_date, complaint) values ('${P.one}', now(), 'زيارة تجربة')`)); [h] = await last(); assert.deepEqual([h.op, h.before, h.after, h.actor], ['add', null, null, aid('archive')]); const visit = h.row_id;
  await db.exec(`insert into public.patient_visit_medications(visit_id, medicine_name, dosage, frequency_hours, duration_days, start_date, start_time) select '${visit}', m, '1', 8, 3, current_date, '08:00' from unnest(array['دواء أ', 'دواء ب']) m`); assert.equal((await last())[0].patient_id, P.one, 'a medicine finds its patient');
  // a big value is measured, not copied
  await db.exec(`update public.patient_medical_reports set body_text = repeat('x', 150000) where patient_id = '${P.one}'; update public.patient_medical_reports set body_text = 'قصير' where patient_id = '${P.one}'`); [h] = await last(); assert.equal(h.before.body_text.too_big > 100000, true); assert.equal(h.after.body_text, 'قصير'); assert.equal(h.actor, null, 'a script has no account');
  // void: today's rights, with a reason, nothing lost, children included
  const voids = (k, t, r, why) => err(k, `select public.medical_record_void('${t}', '${r}', ${why === null ? 'null' : `'${why}'`})`);
  assert.match(await voids('archive', 'patient_visits', visit, ''), /اكتب سبب/); assert.match(await voids('archive', 'patient_visits', visit, null), /اكتب سبب/); assert.match(await voids('archive', 'patient_visits', visit, 'اتسجلت غلط'), /^ok/); assert.match(await voids('gm', 'patient_visits', visit, 'اتسجلت غلط'), /^ok/);
  for (const k of ['reception', 'reception_view', 'cs', 'doctor', 'doctor_ref', 'nursing', 'assistant', 'head_nursing', 'psychologist', 'designer']) assert.match(await voids(k, 'patient_visits', visit, 'اتسجلت غلط'), /مالوش صلاحية/, k + ' could not delete and cannot void');
  assert.match(await voids('archive', 'patient_accounts', visit, 'اتسجلت غلط'), /ما بيتلغيش/); assert.match(await voids('archive', 'patient_visits; x', visit, 'اتسجلت غلط'), /ما بيتلغيش/); assert.match(await voids('archive', 'patient_visits', id('0', 1), 'اتسجلت غلط'), /اتلغى قبل كده/);
  await as('archive', () => db.exec(`select public.medical_record_void('patient_visits', '${visit}', '  اتسجلت   غلط ')`)); const v3 = await last(3);
  assert.deepEqual(v3.map(x => [x.tbl, x.op, x.reason, x.patient_id, x.actor]).sort(), [['patient_visit_medications', 'remove', 'اتسجلت غلط', P.one, aid('archive')], ['patient_visit_medications', 'remove', 'اتسجلت غلط', P.one, aid('archive')], ['patient_visits', 'remove', 'اتسجلت غلط', P.one, aid('archive')]]);
  assert.equal(v3.find(x => x.tbl === 'patient_visits').before.complaint, 'زيارة تجربة', 'the whole record is kept'); assert.equal(await val(`select count(*) from public.patient_visits where id = '${visit}'`), 0, 'and it left the file');
  await as('archive', () => db.exec(`delete from public.patient_lab_requests where patient_id = '${P.one}'`)); [h] = await last(); assert.deepEqual([h.op, h.reason], ['remove', null], 'an older screen: kept in full, no reason, and the reason of the void before it is not reused'); assert(h.before.report_date);
  // taking the whole file out keeps every record
  await db.exec(`insert into public.patients(id, patient_code, full_name, phone, age) values ('${id('c', 5)}', 'P-T-5', 'مريض تجربة خامس', '01900000055', 30); insert into public.patient_visits(id, patient_id, visit_date) values ('${id('1', 1)}', '${id('c', 5)}', now()), ('${id('1', 2)}', '${id('c', 5)}', now());
    insert into public.patient_visit_medications(visit_id, medicine_name, dosage, frequency_hours, duration_days, start_date, start_time) values ('${id('1', 1)}', 'أ', '1', 8, 3, current_date, '08:00'), ('${id('1', 2)}', 'ب', '1', 8, 3, current_date, '08:00')`);
  await as('archive', () => db.exec(`select public.medical_record_void('patients', '${id('c', 5)}', 'ملف مكرر')`)); assert.deepEqual((await q(`select tbl, count(*)::int n, bool_and(reason = 'ملف مكرر') r from public.medical_history where patient_id = '${id('c', 5)}' and op = 'remove' group by 1 order by 1`)), [{ tbl: 'patient_visit_medications', n: 2, r: true }, { tbl: 'patient_visits', n: 2, r: true }, { tbl: 'patients', n: 1, r: true }]);
  // every table has the trigger, and every one works
  for (const t of TABLES) assert.equal(Number(await val(`select count(*) from pg_trigger where tgrelid = 'public.${t}'::regclass and tgname like 'zz_medical_history%'`)), 2, t);

  // ---- who reads it
  // a line of every closed part: changed, and removed; the behaviour form is found by its kind although a change line does not carry it, also after it is gone
  const forms = { live: id('4', 1), gone: id('4', 2), skills: id('4', 3) };
  await as('archive', () => db.exec(Object.entries(forms).map(([k, f]) => `insert into public.patient_development_assessments(id, patient_id, assessment_kind, details, created_by, updated_by) values ('${f}', '${P.one}', '${k === 'skills' ? 'skills' : 'behavior'}', '{}', '${aid('archive')}', '${aid('archive')}');
    update public.patient_development_assessments set details = '{"note":"${k === 'skills' ? 'مهارة ظاهرة' : 'سلوك مخفي'}"}' where id = '${f}';`).join('\n')));
  await db.exec(`delete from public.patient_development_assessments where id = '${forms.gone}'`);
  await as('archive', () => db.exec(`insert into public.patient_speech_sessions(patient_id, session_number, goals) values ('${P.one}', 7, 'تخاطب مخفي'); update public.patient_speech_sessions set homework = 'تخاطب مخفي' where patient_id = '${P.one}' and session_number = 7; update public.patient_speech_profiles set therapy_goal = 'تخاطب مخفي' where patient_id = '${P.one}';
    select public.medical_record_void('patient_speech_sessions', (select id from public.patient_speech_sessions where patient_id = '${P.one}' and session_number = 7), 'سبب تجربة')`));
  await as('archive', () => db.exec(`update public.patient_psychology_sessions set specialist_notes = 'ملاحظة سرية' where patient_id = '${P.one}'; update public.patient_development_assessments set assessment_date = '2026-12-01', details = '{"assessment_date":"2026-12-01"}' where patient_id = '${P.one}'`));
  await as('head_nursing', () => db.exec(`update public.patient_files set review_status = 'approved' where patient_id = '${P.one}'`));
  const reads = async (k, p = 'one') => as(k, async () => { try { return await val(`select public.medical_file_history('${P[p]}')`); } catch (e) { return e.message; } }), kinds = r => typeof r === 'string' ? r : new Set(r.rows.map(x => x.kind));
  const check = async (withAccess) => {
    const HID = /سرية|سلوك مخفي|تخاطب مخفي/, PART = ['patient_speech_profiles', 'patient_speech_sessions', 'patient_psychology_profiles', 'patient_psychology_sessions'], flags = x => [x.psychology, x.speech, x.behavior].map(Number).join('');
    for (const k of ['boss2', 'archive', 'head_nursing', 'nursing_head']) { const x = await reads(k), t = JSON.stringify(x), s = kinds(x); for (const w of [/سرية/, /سلوك مخفي/, /تخاطب مخفي/, /مهارة ظاهرة/]) assert.match(t, w, k); for (const p of PART) assert(s.has(p), k + ' ' + p); assert.equal(flags(x), '111', k); assert(x.rows.some(r => r.kind === 'patient_speech_sessions' && r.op === 'remove'), k); }
    for (const k of ['boss2', 'archive', 'head_nursing']) { const s = kinds(await reads(k)); assert(s.has('patient_psychology_sessions') && s.has('patient_visits') && s.has('patient_files') && s.has('patient_development_assessments'), k); }
    let r = await reads('gm'); assert(kinds(r).has('patient_psychology_sessions') && r.psychology === true && !kinds(r).has('patient_files'), 'general manager: psychology yes, files only with the archive flag, as today'); assert(kinds(r).has('patient_speech_sessions') && !kinds(r).has('patient_development_assessments')); assert.equal(flags(r), '110', 'general manager: the forms only with the archive flag, as in the file');
    for (const k of ['reception', 'reception_view', 'cs', 'reception_archive', 'cs_review', 'nursing_archive', 'nursing_review']) { r = await reads(k); assert(kinds(r).has('patient_visits'), k); assert(!kinds(r).has('patient_psychology_sessions') && !kinds(r).has('patient_psychology_profiles') && r.psychology === false, k + ': never the psychology part'); assert.doesNotMatch(JSON.stringify(r), HID, k + ': not one word of the three'); for (const p of PART) assert(!kinds(r).has(p), k + ' ' + p); assert.equal(flags(r), '000', k);
      const f = r.rows.filter(x => x.kind === 'patient_development_assessments'); if (/archive|review/.test(k)) { assert(f.length > 0 && kinds(r).has('patient_files'), k + ': skills forms and documents stay'); assert.match(JSON.stringify(f), /مهارة ظاهرة/); } else assert.equal(f.length, 0, k); }
    for (const k of ['nursing', 'assistant', 'designer', 'accountant', 'fm', 'doctor_other', 'left_doctor', 'psychologist_other']) assert.match(await reads(k), /مالوش صلاحية/, k);
    r = await reads('doctor'); if (!withAccess) assert.match(r, /مالوش صلاحية/); else { assert(kinds(r).has('patient_visits') && !kinds(r).has('patient_psychology_sessions') && !kinds(r).has('patient_development_assessments')); assert(kinds(r).has('patient_speech_sessions'), 'the treating doctor reads speech, as in the file'); assert.equal(flags(r), '010'); assert.equal(r.rows.filter(x => x.kind === 'patient_files').length, 1, 'not the identity document'); }
    r = await reads('psychiatrist'); if (withAccess) { assert(kinds(r).has('patient_psychology_sessions')); assert.equal(flags(r), '111'); } else assert.match(r, /مالوش صلاحية/);
  };
  await check(false);
  await db.exec(`insert into public.patient_doctor_assignments(patient_id, doctor_id, assigned_by) values ('${P.one}', '${aid('doctor_ref')}', '${aid('boss2')}')`); assert(kinds(await reads('doctor_ref')).has('patient_visits')); { const x = await reads('doctor_ref'); for (const p of ['patient_psychology_sessions', 'patient_speech_profiles', 'patient_speech_sessions', 'patient_development_assessments']) assert(!kinds(x).has(p), 'referred doctor: ' + p); assert.doesNotMatch(JSON.stringify(x), /سرية|سلوك مخفي|تخاطب مخفي/); } assert.match(await reads('doctor_ref', 'two'), /مالوش صلاحية/);
  const sample = (await reads('archive')).rows; for (const x of sample) for (const b of [x.before, x.after]) for (const k of ['drive_file_id', 'checksum', 'patient_id', 'created_by']) assert(!b || !(k in b), 'technical key ' + k); assert.equal(sample[0].by === undefined, false); assert(sample.some(x => x.by === 'حساب تجربة 8'), 'the account name');
  for (const k of ['archive', 'boss2', 'reception']) for (const s of ['select * from public.medical_history', 'delete from public.medical_history', `insert into public.medical_history(tbl, row_id, op) values ('x', gen_random_uuid(), 'add')`]) assert.match(await err(k, s), /permission denied/, k);
  await db.exec('set role service_role'); await assert.rejects(db.exec('select * from public.medical_history'), /permission denied/); await db.exec('reset role');
  for (const f of ['medical_record_void(text,uuid,text)', 'medical_file_history(uuid,bigint)', 'medical_history_write()']) assert.equal(await val(`select has_function_privilege('anon', 'public.${f}', 'execute')`), false);
  // ---- with the other migrations of the day, when they are here
  if (fs.existsSync(ACCESS)) { await db.exec(read(ACCESS)); await check(true); console.log('also with ' + ACCESS.split('/').pop()); }   // the smoking file is part of the base as soon as it is in the folder

  // pages of 30
  await db.exec(`do $$ begin for i in 1 .. 40 loop update public.patient_visits set complaint = 'ت' || i where patient_id = '${P.one}'; end loop; end $$`); let r = await reads('archive'); assert.equal(r.rows.length, 30); assert.equal(r.more, true);
  const older = await as('archive', () => val(`select public.medical_file_history('${P.one}', ${r.rows.at(-1).id})`)); assert(older.rows.length > 5 && older.rows[0].id < r.rows.at(-1).id);

  // ---- the write cost: 2,000 visits added and changed
  const bytes = () => val(`select pg_total_relation_size('public.medical_history')`), b0 = Number(await bytes()); await speed('warm2'); const b1 = Number(await bytes()); const timed = Math.min(await speed('d'), await speed('e'), await speed('f'));
  const per = (timed - plain) / 4000; console.log(`write cost: ${plain.toFixed(0)} ms → ${timed.toFixed(0)} ms for 4,000 writes = +${per.toFixed(3)} ms per write; ${Math.round((b1 - b0) / 4000)} bytes per write (with indexes)`); assert(per < 1, 'less than 1 ms per write');
  await db.exec(`delete from public.patient_visits where patient_id = '${P.two}'`);

  // ---- rollback keeps a history that has rows, then the file applies again on it
  const kept = await total(); await db.exec(read(RB)); assert.equal(await total(), kept);
  assert.deepEqual(await q(`select tgrelid::regclass::text t, tgname from pg_trigger where not tgisinternal and tgname <> '_ro_wall' order by 1, 2`), trigWas, 'every other trigger as before');
  await as('archive', () => db.exec(`update public.patient_speech_sessions set session_number = 2 where patient_id = '${P.one}'`)); assert.equal(await total(), kept, 'nothing written after the rollback');
  await db.exec(read(MIG)); assert.equal(await total(), kept); await assert.rejects(db.exec(read(MIG)), /تم تطبيق/); await db.exec('rollback').catch(() => {});
  await db.exec('truncate public.medical_history'); await db.exec(read(RB)); assert.equal(await val(`select to_regclass('public.medical_history')`), null, 'an empty history goes');
  console.log('medical-file-history-sql: OK'); process.exit(0);
})().catch(e => { console.error(e.message.slice(0, 600), e.where || '', (e.stack || '').split('\n').filter(l => /tests\//.test(l)).slice(0, 3).join('\n')); process.exit(1); });
