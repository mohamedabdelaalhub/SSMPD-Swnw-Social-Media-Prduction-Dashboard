// The live dry-run (tests/medical-file-access-live-rollback.sql) holds the migration and the rollback word for word, passes every step on the real schema in PGlite, can fail, and keeps nothing.
const assert = require('node:assert/strict'), { base, seed, api, read } = require('./helpers/medfile-db.cjs');
const MIG = 'supabase/migrations/20261227160000_medical_file_access.sql', RB = 'supabase/rollbacks/20261227160000_medical_file_access.rollback.sql', F = 'tests/medical-file-access-live-rollback.sql';
(async () => {
  const body = f => { const x = read(f); return x.slice(x.indexOf('\nbegin;\n') + 8, x.lastIndexOf('\ncommit;')); }, s = read(F);
  assert(s.includes(body(MIG)), 'migration body differs'); assert(s.includes(body(RB)), 'rollback body differs'); assert.match(s, /\nrollback;\s*$/); assert.doesNotMatch(s, /^commit;/m);
  const db = await base('20261227160000'); await seed(db); const { val } = api(db), rows = async x => (await db.exec(x)).filter(r => r.fields.some(f => f.name === 'result')).at(-1).rows;
  const t = await rows(s), bad = t.filter(r => r.result === 'FAIL'); if (process.env.SHOW) console.table(t); assert.deepEqual(bad, []);
  assert.deepEqual([t.filter(r => r.result === 'PASS').length, t.filter(r => r.result === 'INFO').length], [61, 3]);
  // a migration that forgot reception is caught, and the failures come first
  const wrong = await rows(s.replace("or not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('nursing'))", 'or true')); assert.equal(wrong[0].result, 'FAIL'); assert(wrong.filter(r => r.result === 'FAIL').length >= 3);
  // one that forgot nursing, one that left speech as it was, one that left behaviour as it was
  const failed = async (from, to) => { assert(s.includes(from), from); return (await rows(s.replace(from, () => to))).filter(r => r.result === 'FAIL').map(r => r.step.split(' ')[0]); };
  assert((await failed(" or public.has_role('nursing')))) $$;", '))) $$;')).includes('N1'));
  assert((await failed('on public.patient_speech_sessions for select to authenticated using ((select public.psychology_archive_ok()))', 'on public.patient_speech_sessions for select to authenticated using (public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads())')).includes('S01'));
  assert((await failed("(public.has_archive_access() or public.has_archive_review_access()) and (assessment_kind = 'skills' or (select public.psychology_archive_ok()))", 'public.has_archive_access() or public.has_archive_review_access()')).includes('B03'));
  assert.equal(await val(`select count(*) from public.admins where email like 'medfile-%'`), 0); assert.equal(await val(`select to_regprocedure('public.my_treated_patients(boolean)')`), null);
  console.log('medical-file-access-live-sql: OK (' + t.length + ' rows)'); process.exit(0);
})().catch(e => { console.error(e.message, e.where || '', (e.query || '').slice(0, 200)); process.exit(1); });
