// 20261227160000_medical_file_access on the REAL schema (tests/helpers/medfile-db.cjs): one case per role, before and after, read and write, then the rollback puts everything back.
// Before the migration reception, customer service and nursing accounts with an archive flag read psychology, speech and behaviour rows, and the treating doctor reads nothing (that is what this file fixes). Invented rows only.
const assert = require('node:assert/strict'), { base, seed, api, appt, id, aid, P, WS, MED, names, read } = require('./helpers/medfile-db.cjs');
const MIG = 'supabase/migrations/20261227160000_medical_file_access.sql', RB = 'supabase/rollbacks/20261227160000_medical_file_access.rollback.sql';
const PSY = ['patient_psychology_profiles', 'patient_psychology_sessions'], SPEECH = ['patient_speech_profiles', 'patient_speech_sessions'], DEV = 'patient_development_assessments', CLOSED = [...PSY, ...SPEECH, DEV];   // DEV: the seeded row is a behaviour one
const DESK = ['reception', 'cs', 'reception_view', 'reception_archive', 'cs_review'], NURSES = ['nursing_archive', 'nursing_review'];   // the closed accounts that read something today
(async () => {
  const db = await base('20261227160000'); await seed(db);
  const { as, val, q, count, err } = api(db);
  await appt(db, 'one', 1); await appt(db, 'one', 4); await appt(db, 'one', 5); await appt(db, 'two', 6); await appt(db, 'one', 7); await appt(db, 'one', 8);
  await appt(db, 'one', 2, 'booked', 0);                                                                                   // today, still booked
  await appt(db, 'one', 3, 'cancelled'); await appt(db, 'one', 3, 'no_show'); await appt(db, 'one', 3, 'booked', -5); await appt(db, 'one', 3, 'booked', 5);   // never treated him
  await db.exec(`insert into public.patient_doctor_assignments(patient_id, doctor_id, assigned_by) values ('${P.one}', '${aid('doctor_ref')}', '${aid('boss2')}');
    insert into psychcare.records(patient_id, specialty, record_kind, data, created_by) values ('${P.one}', 'psychology', 'session', '{}', '${aid('psychologist_other')}'), ('${P.one}', 'speech', 'session', '{}', '${aid('psychologist_other')}');
    insert into psychcare.records(patient_id, specialty, record_kind, data, created_by) values ('${P.one}', 'behavior', 'session', '{}', '${aid('psychologist_other')}')`);
  const matrix = async () => { const m = {}; for (const k of names) { m[k] = {}; for (const t of MED) m[k][t] = await count(k, t); } return m; };
  // the skills forms are not part of the rule: who counts one, with a row that lives for this count only
  const skills = async () => { await db.exec(`set session_replication_role = replica; insert into public.${DEV}(patient_id, assessment_kind, details, created_by, updated_by) values ('${P.one}', 'skills', '{}', '${aid('boss2')}', '${aid('boss2')}'); set session_replication_role = origin`); const m = {};
    for (const k of names) m[k] = await as(k, async () => Number(await val(`select count(*) from public.${DEV} where assessment_kind = 'skills'`))); await db.exec(`delete from public.${DEV} where assessment_kind = 'skills'`); return m; };
  const snap = (k, p = 'one') => as(k, async () => { try { return await val(`select public.psychology_snapshot('${P[p]}')`); } catch (e) { return e.message; } });
  const pols = () => q(`select tablename, policyname, permissive, cmd, roles::text r, qual, with_check from pg_policies where schemaname = 'public' and tablename like 'patient%' order by 1, 2`);
  const fns = () => q(`select oid::regprocedure::text f, md5(pg_get_functiondef(oid)) m, proacl::text a from pg_proc where prokind = 'f' and pronamespace in ('public'::regnamespace, 'psychcare'::regnamespace, 'clinic_reception'::regnamespace) order by 1`);

  const was = await matrix(), skillsWas = await skills(), polWas = await pols(), fnWas = await fns();
  for (const k of DESK.concat(NURSES)) for (const t of [...PSY, ...SPEECH]) assert.equal(was[k][t], 1, `before: ${k} reads ${t}`);
  for (const k of ['reception_archive', 'cs_review', ...NURSES]) assert.equal(was[k][DEV], 1, `before: ${k} reads the behaviour forms`);
  for (const k of ['doctor', 'psychiatrist', 'psychologist']) for (const t of MED) assert.equal(was[k][t], 0, `before: ${k} reads nothing of ${t}`);
  for (const t of MED) assert.equal(was.doctor_plain[t], /prescriptions|_requests/.test(t) ? 1 : 0, `before: on the day itself, prescriptions and requests only (${t})`);

  // a medical report: the doctor's present right (20261215900000), under his own doctor key only, before and after this migration
  const report = (k, key) => err(k, `insert into public.patient_medical_reports(patient_id, report_date, body_text, doctor_name, doctor_key) values ('${P.one}', current_date, 'x', 'طبيب تجربة', ${key ? `'${key}'` : 'null'}) returning id`);
  const reports = async when => {
    for (const [k, key] of [['doctor', 'TD1'], ['doctor_plain', 'TD2'], ['psychiatrist', 'TD4']]) assert.match(await report(k, key), /^ok 1$/, `${when}: ${k} writes a report under his own name`);
    for (const key of ['TD2', null]) assert.match(await report('doctor', key), /row-level security/, `${when}: not under ${key || 'no linked doctor'}`); };
  await reports('before');

  await db.exec(read(MIG));
  await reports('after');
  const now = await matrix(), skillsNow = await skills();
  for (const [status, key] of [['approved', 'TD2'], ['pending', 'TD2'], ['approved', null]]) {
    await db.exec(`update public.patient_medical_reports set status = '${status}', doctor_key = ${key ? `'${key}'` : 'null'}, created_by = '${aid('boss2')}' where patient_id = '${P.one}'`);
    assert.match(await err('doctor', `update public.patient_medical_reports set body_text = 'y' where patient_id = '${P.one}'`), /التقرير اتعتمد|انت كتبتها بس/, `he reads the ${status} report of someone else and cannot change it`); }
  // reception, customer service and nursing, with and without an archive flag: psychology, speech and behaviour gone, nothing else moved
  for (const k of [...DESK, 'keyed_reception', 'nursing', ...NURSES]) for (const t of MED) assert.equal(now[k][t], CLOSED.includes(t) ? 0 : was[k][t], `${k} ${t}`);
  for (const k of NURSES) for (const t of MED.filter(t => !CLOSED.includes(t))) assert(now[k][t] > 0, `${k} still reads ${t}`);
  for (const k of names.filter(k => !['doctor', 'doctor_plain', 'psychiatrist'].includes(k))) assert.equal(skillsNow[k], skillsWas[k], `skills forms: ${k} as before`);
  for (const k of ['reception_archive', 'nursing_archive']) assert.equal(skillsNow[k], 1, `skills forms stay for ${k}`);
  // nobody else lost anything, and these did not gain anything either
  for (const k of ['boss2', 'gm', 'archive', 'head_nursing', 'nursing_head', 'nursing', 'assistant', 'doctor_other', 'doctor_ref', 'accountant', 'fm', 'designer', 'psychologist_other', 'left_doctor']) assert.deepEqual(now[k], was[k], `${k} is unchanged`);
  for (const k of ['boss2', 'gm', 'archive', 'head_nursing', 'nursing_head']) for (const t of [...PSY, ...SPEECH]) assert.equal(now[k][t], 1, `${k} keeps ${t}`);
  for (const k of ['boss2', 'archive', 'head_nursing', 'nursing_head']) assert.equal(now[k][DEV], 1, `${k} keeps the behaviour forms`);
  // the treating doctor: the file of this patient, without the identity document; not psychology / behaviour; nothing of another patient
  for (const k of ['doctor', 'doctor_plain']) for (const t of MED) assert.equal(now[k][t], PSY.includes(t) || t === 'patient_development_assessments' ? 0 : 1, `${k} ${t}`);
  for (const t of MED) assert.equal(now.psychiatrist[t], 1, `psychiatrist ${t}`);
  for (const t of MED) assert.equal(now.psychologist[t], PSY.includes(t) || t === 'patient_development_assessments' ? 1 : 0, `psychology specialist: psychology and behaviour only (${t})`);
  for (const k of ['doctor', 'doctor_plain', 'psychiatrist', 'psychologist']) for (const t of MED) assert.equal(await count(k, t, 'two'), 0, `${k}: no other patient (${t})`);
  for (const t of PSY) assert.equal(await count('psychologist_other', t, 'two'), 1, 'the other psychologist: his own patient');
  assert.equal(await as('doctor', () => val(`select count(*) from public.patients`)), 0, 'the patients table (phone, identity) stays closed to him');
  assert.equal(await as('doctor', () => val(`select category from public.patient_files`)), 'lab_result');
  // the children of a report / a visit
  await db.exec(`insert into public.patient_visit_medications(visit_id, medicine_name, dosage, frequency_hours, duration_days, start_date, start_time) select id, 'x', '1', 8, 3, current_date, '08:00' from public.patient_visits`).catch(async () => { await db.exec('rollback').catch(() => {}); throw Error('visit medication fixture'); });
  assert.equal(await as('doctor', () => val('select count(*) from public.patient_visit_medications')), 1); assert.equal(await as('doctor_other', () => val('select count(*) from public.patient_visit_medications')), 0);
  // an order on another doctor's visit makes him a treating doctor too
  assert.equal(await count('doctor_other', 'patient_visits', 'two'), 0);
  await db.exec(`set session_replication_role = replica; insert into clinic_reception.visits(id, workspace_id, appointment_id, patient_id, opened_by) select '${id('7', 1)}', workspace_id, id, patient_id, created_by from clinic_reception.appointments where patient_id = '${id('f', 2)}' limit 1;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by) values ('${WS}', '${id('7', 1)}', '${id('9', 1)}', '${id('8', 3)}', 1, '{}', 'cancelled', '${aid('boss2')}'); set session_replication_role = origin`);
  assert.equal(await count('doctor_other', 'patient_visits', 'two'), 0, 'a cancelled order is not treatment');
  await db.exec(`set session_replication_role = replica; update clinic_reception.orders set status = 'completed'; set session_replication_role = origin`);
  assert.equal(await count('doctor_other', 'patient_visits', 'two'), 1); assert.equal(await count('doctor_other', 'patient_psychology_sessions', 'two'), 0, 'a chest («التنفسية») doctor is not a psychology doctor');
  // read only: he changes nothing
  for (const k of ['doctor', 'psychiatrist', 'psychologist']) for (const t of MED.filter(t => !['patient_files', 'patient_prescriptions', 'patient_medical_reports'].includes(t))) {
    assert.match(await err(k, `delete from public.${t}`), /^ok 0$|permission denied/, `${k} deletes nothing of ${t}`);
    assert.match(await err(k, `update public.${t} set patient_id = patient_id`), /^ok 0$|permission denied/, `${k} changes nothing of ${t}`); }
  for (const t of ['patient_prescriptions', 'patient_medical_reports', 'patient_files']) assert.match(await err('doctor', `delete from public.${t}`), /^ok 0$/);
  assert.match(await err('doctor', `insert into public.patient_visits(patient_id, visit_date) values ('${P.one}', now())`), /row-level security/);
  const dev = (k, kind) => err(k, `insert into public.${DEV}(patient_id, assessment_kind, details, created_by, updated_by) values ('${P.one}', '${kind}', '{}', '${aid(k)}', '${aid(k)}')`);
  for (const k of ['reception_archive', 'nursing_archive']) {
    for (const t of [...PSY, ...SPEECH]) { assert.match(await err(k, `update public.${t} set specialist_notes = 'y'`), /^ok 0$/, `${k} changes nothing of ${t}`); assert.match(await err(k, `delete from public.${t}`), /^ok 0$/, `${k} deletes nothing of ${t}`); }
    for (const t of ['patient_psychology_sessions', 'patient_speech_sessions']) assert.match(await err(k, `insert into public.${t}(patient_id, session_number) values ('${P.one}', 9)`), /row-level security/, `${k} adds nothing to ${t}`);
    assert.match(await err(k, `update public.${DEV} set assessment_date = null`), /^ok 0$/); assert.match(await dev(k, 'behavior'), /row-level security/); assert.match(await dev(k, 'skills'), /^ok 1$/, `${k} still writes a skills form`);
    assert.match(await err(k, `update public.patient_visits set complaint = 'y' where patient_id = '${P.one}'`), /^ok 1$/, `${k} still writes a visit`); }
  for (const k of ['archive', 'gm', 'nursing_head']) for (const t of [...PSY, ...SPEECH]) assert.match(await err(k, `update public.${t} set specialist_notes = 'y' where patient_id = '${P.one}'`), /^ok 1$/, `${k} still writes ${t}`);
  for (const kind of ['behavior', 'skills']) assert.match(await dev('archive', kind), /^ok 1$/); assert.match(await err('archive', `update public.${DEV} set assessment_date = null where patient_id = '${P.one}'`), /^ok 1$/);
  // the functions around the policies
  let s; for (const k of ['reception_archive', 'cs_review', ...NURSES]) { s = await snap(k); assert.deepEqual([s.psychology_hidden, s.specialties_hidden, s.can_add], [true, true, false], k);
    for (const x of ['records', 'psychology_profiles', 'psychology_sessions', 'speech_profiles', 'speech_sessions', 'behavior_assessments']) assert.deepEqual(s[x], [], `${k}: ${x}`); }
  for (const sp of ['psychology', 'speech', 'behavior']) for (const [k, re] of [['reception_archive', /مالوش صلاحية/], ['nursing_archive', /مالوش صلاحية/], ['archive', /^ok/], ['nursing_head', /^ok/]])
    assert.match(await err(k, `select public.psychology_command('record_add', '{"patient_id":"${P.one}","specialty":"${sp}","record_kind":"assessment","data":{"specialist_notes":"abc"}}', gen_random_uuid())`), re, `${k} adds ${sp}`);
  s = await snap('psychologist'); assert.equal(s.psychology_sessions.length, 1); assert.deepEqual(s.records.map(r => r.specialty), ['psychology'], 'the treating psychologist reads psychology only'); assert.equal(s.can_add, false);
  assert.match(await err('psychologist', `select public.psychology_command('record_add', '{"patient_id":"${P.one}","specialty":"psychology","record_kind":"assessment","data":{}}', gen_random_uuid())`), /طلب استعراض/, 'reading did not become writing');
  assert.match(await snap('psychologist', 'two'), /طلب استعراض/, 'not his patient: the request, as before');
  s = await snap('psychologist_other'); assert.equal(s.records.length, 3, 'his own records, as before'); assert.equal(s.psychology_sessions.length, 0);
  for (const k of ['archive', 'gm', 'head_nursing', 'nursing_head']) { s = await snap(k); for (const x of ['psychology_sessions', 'speech_profiles', 'speech_sessions', 'behavior_assessments']) assert.equal(s[x].length, 1, `${k}: ${x}`); assert.equal(s.records.length, 3); assert.deepEqual([s.psychology_hidden, s.specialties_hidden, s.can_add], [false, false, true]); }
  for (const k of ['reception', 'cs', 'doctor']) assert.match(await snap(k), /لا توجد صلاحية/);
  for (const [k, ok] of [['doctor', true], ['doctor_other', false], ['reception', true], ['nursing', false]]) { const r = await err(k, `select public.patient_allergy_state('${P.one}')`); assert.equal(/^ok/.test(r), ok, `allergy ${k}: ${r}`); }
  for (const [k, ok] of [['doctor', true], ['doctor_other', false]]) assert.equal(/^ok/.test(await err(k, `select public.rx_adherence('${P.one}')`)), ok, 'adherence ' + k);
  const acc = (k, p = 'one') => as(k, () => val(`select public.patient_file_access('${P[p]}')`));
  assert.deepEqual(await acc('doctor'), { treating: true, read_only: true, psychology: false, speech: true, behavior: false, skills: true, requests: false }); assert.deepEqual(await acc('doctor_plain'), { treating: true, read_only: true, psychology: false, speech: true, behavior: false, skills: true, requests: true });
  assert.deepEqual(await acc('doctor', 'two'), { treating: false, read_only: false, psychology: false, speech: false, behavior: false, skills: false, requests: false }); assert.equal((await acc('psychiatrist')).psychology, true);
  assert.deepEqual(await acc('reception'), { treating: false, read_only: false, psychology: false, speech: false, behavior: false, skills: false, requests: false }); assert.equal((await acc('gm')).psychology, true); assert.equal((await acc('doctor_ref')).read_only, false);
  const parts = async k => { const a = await acc(k); return [a.psychology, a.speech, a.behavior, a.skills].map(Number).join(''); };   // what the screens are told
  for (const [k, e] of [['archive', '1111'], ['head_nursing', '1111'], ['nursing_head', '1111'], ['gm', '1100'], ['reception', '0000'], ['reception_archive', '0001'], ['cs_review', '0001'], ['nursing', '0000'], ['nursing_archive', '0001'], ['nursing_review', '0001'], ['doctor', '0101'], ['psychiatrist', '1111'], ['psychologist', '1010'], ['doctor_ref', '0000']]) assert.equal(await parts(k), e, 'parts: ' + k);
  const mine = (k, t) => as(k, () => val(`select public.my_patient_files(${t ? `'${t}'` : 'null'})`));
  assert.deepEqual((await mine('doctor')).map(x => Object.keys(x).sort().join()), ['age,code,id,last,name'], 'his list, without a phone'); assert.equal((await mine('doctor', 'P-T-1')).length, 1); assert.equal((await mine('doctor', 'P-T-2')).length, 0);
  for (const k of ['reception', 'nursing', 'gm', 'left_doctor', 'keyed_reception']) assert.deepEqual(await mine(k), [], k + ' has no «my patients»');
  // the branch wall is above the new reading
  await db.exec(`create or replace function public.my_branch_ids() returns uuid[] language sql stable as $$ select '{}'::uuid[] $$`);
  assert.equal(await count('doctor', 'patient_visits'), 0); assert.equal((await acc('doctor')).treating, false);
  await db.exec(`select 1`); const orig = fnWas.find(f => /^(public\.)?my_branch_ids\(/.test(f.f)); assert(orig);
  for (const f of ['my_treated_patients(boolean)', 'psychology_archive_ok()', 'patient_file_access(uuid)', 'my_patient_files(text)']) assert.equal(await val(`select has_function_privilege('anon', 'public.${f}', 'execute')`), false, 'anon: ' + f);
  for (const f of ['psychcare.psychology_view(uuid)', 'psychcare.specialty_view(uuid)', 'psychcare.psychology_own()', 'clinic_reception.psychology_department(text)']) assert.equal(await val(`select has_function_privilege('authenticated', '${f}', 'execute')`), false, 'closed: ' + f);

  await db.exec(read(RB));
  assert.deepEqual(await pols(), polWas, 'rollback: every policy back'); assert.deepEqual((await fns()).filter(f => !/my_branch_ids/.test(f.f)), fnWas.filter(f => !/my_branch_ids/.test(f.f)), 'rollback: every function and grant back');
  await db.exec(read(MIG)); await assert.rejects(db.exec(read(MIG)), /تم تطبيق/); await db.exec('rollback').catch(() => {});
  if (process.env.MATRIX) for (const [n, m] of [['before', was], ['after', now]]) { console.log(n); console.table(Object.fromEntries(names.map(k => [k, Object.fromEntries(MED.map(t => [t.slice(8), m[k][t]]))]))); }
  console.log('medical-file-access-sql: OK'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
