// 20261229120000_head_nurse_closed_files on the real schema (tests/helpers/medfile-db.cjs): head nursing is closed to psychology, speech and behaviour like nursing; nobody else moves; the rollback puts everything back. Invented rows only.
const assert = require('node:assert/strict'), { base, seed, api, P, MED, names, read } = require('./helpers/medfile-db.cjs');
const MIG = 'supabase/migrations/20261229120000_head_nurse_closed_files.sql', RB = 'supabase/rollbacks/20261229120000_head_nurse_closed_files.rollback.sql';
const CLOSED = ['patient_psychology_profiles', 'patient_psychology_sessions', 'patient_speech_profiles', 'patient_speech_sessions', 'patient_development_assessments'];
(async () => {
  const db = await base('20261229120000'); await seed(db);
  const { as, val, q, count } = api(db);
  const all = async () => { const m = {}; for (const k of names) { m[k] = { history: await as(k, async () => { try { return (await val(`select public.medical_file_history('${P.one}')::text`)); } catch (e) { return e.message; } }),
    window: await as(k, () => val('select public.psychology_archive_ok()')) }; for (const t of MED) m[k][t] = await count(k, t); } return m; };
  const fns = () => q(`select oid::regprocedure::text f, md5(pg_get_functiondef(oid)) m, proacl::text a from pg_proc where prokind = 'f' and pronamespace in ('public'::regnamespace, 'psychcare'::regnamespace, 'clinic_reception'::regnamespace) order by 1`);
  // changes of the file, so that the history has a line of a closed kind and one of an open kind
  await db.exec(`update public.patient_psychology_sessions set specialist_notes = 'سطر مغلق' where patient_id = '${P.one}'; update public.patient_medical_profile set chronic_conditions = '["سطر مفتوح"]' where patient_id = '${P.one}'`);
  const was = await all(), f0 = await fns(), HEADS = ['head_nursing', 'nursing_head'];
  for (const k of HEADS) for (const t of CLOSED) assert.equal(was[k][t], 1, `before: ${k} reads ${t}`);
  await db.exec(read(MIG));
  const now = await all(), f1 = await fns();
  for (const k of HEADS) { assert.equal(now[k].window, false); for (const t of MED) assert.equal(now[k][t], CLOSED.includes(t) ? 0 : was[k][t], `${k} ${t}`);
    assert(/سطر مغلق/.test(was[k].history), `before: ${k} sees the closed line`); assert(!/سطر مغلق/.test(now[k].history), `${k}: the closed line is gone`); assert(/سطر مفتوح/.test(now[k].history), `${k}: the open line stays`); }
  for (const k of names.filter(k => !HEADS.includes(k))) assert.deepEqual(now[k], was[k], `${k} is unchanged`);
  // a manager who is also head nursing keeps it through the other role
  await db.exec(`insert into public.admin_extra_roles(admin_id, role) select id, 'head_nursing' from public.admins where email = 'boss2@example.invalid'`);
  assert.equal(await as('boss2', () => val('select public.psychology_archive_ok()')), true);
  assert.deepEqual(f1.filter((x, i) => x.m !== f0[i].m).map(x => x.f).sort(), ['medical_file_history(uuid,bigint)', 'psychcare.psychology_own()', 'psychology_archive_ok()']);
  assert.deepEqual(f1.map(x => x.a), f0.map(x => x.a), 'rights of the functions are unchanged');
  await assert.rejects(() => db.exec(read(MIG)), /مختلف عن المتوقع/); await db.exec('rollback');
  await db.exec(read(RB)); assert.deepEqual(await fns(), f0, 'the rollback is exact');
  console.log('PASS head nurse closed files: head nursing closed, everyone else unchanged, exact rollback.');
})().catch(e => { console.error(e); process.exit(1); });
