// ci:fast
// 20261227100000 on PGlite, on top of the real doctor_day: the nurse's narrow door (today's visit of her section only, the smoking entry only, who / when / before),
// nobody else, doctor_day's new field, the live dry-run holding both bodies word for word, and the rollback.
const assert = require('node:assert/strict'), { makeAllergy, U, P, AP, id, read, WS } = require('./helpers/allergy-db.cjs');
const MIG = 'supabase/migrations/20261227100000_nursing_smoking.sql', RB = 'supabase/rollbacks/20261227100000_nursing_smoking.rollback.sql', LIVE = 'tests/nursing-smoking-live-rollback.sql';
(async () => {
  const live = read(LIVE), between = (f, a, b) => read(f).split(a)[1].split(b)[0];
  assert.ok(live.includes(between(MIG, '-- >>> body >>>\n', '-- <<< body <<<')), 'migration body differs'); assert.ok(live.includes(between(RB, '-- >>> rollback >>>\n', '-- <<< rollback <<<')), 'rollback body differs');
  assert.match(live, /\nrollback;\s*$/); assert.doesNotMatch(live, /^commit;/m);

  const h = await makeAllergy(), { db, q, as, root, refused } = h;
  const NURSE = id('a', 71), OTHER = id('a', 72);
  await root(); await db.exec(`alter table clinic_reception.appointments add column if not exists source text;
    alter table public.patient_medical_profile add column if not exists updated_by uuid, add column if not exists updated_at timestamptz default now();
    insert into public.admins(id, user_id, role, active, name) values ('${NURSE}', '${NURSE}', 'nursing', true, 'ممرضة تجربة'), ('${OTHER}', '${OTHER}', 'nursing', true, 'ممرضة أسنان تجربة');
    create function clinic_reception.is_nurse(p uuid) returns boolean language sql stable security definer as $$ select exists (select 1 from public.admins where id = p and active and role in ('nursing','head_nursing')) $$;
    create function clinic_reception.my_nursing_sections(d date) returns text[] language sql stable security definer as $$ select case when public.my_admin_id() = '${OTHER}' then array['dental'] else array['general'] end $$;
    create or replace function clinic_reception.appointment_section(p uuid) returns text language sql stable as $$ select 'general' $$;
    create or replace function clinic_reception.today() returns date language sql stable as $$ select (now() at time zone 'Africa/Cairo')::date $$;
    create or replace function clinic_reception.access(w uuid, a text) returns uuid language sql stable security definer as $$ select public.my_admin_id() $$`);
  const OLD = [{ name: 'السكر', has: true, medication: 'دواء تجريبي' }, { name: 'التدخين', has: true, medication: '' }, { name: 'drug_allergies', has: false, medication: '' }];
  await q(`insert into public.patient_medical_profile(patient_id, chronic_conditions) values ($1,$2) on conflict (patient_id) do update set chronic_conditions = excluded.chronic_conditions`, [P.one, JSON.stringify(OLD)]);
  const sheet = async () => { await as(U.today); return (await q(`select public.doctor_day('patient', $1) v`, [JSON.stringify({ appointment_id: AP.now })]))[0].v; };
  const before = await sheet();
  // as on the live server, service_role holds a grant too: the rollback then writes the same grants in another order
  await root(); await db.exec(`do $$ begin create role service_role; exception when duplicate_object then null; end $$; revoke all on function public.doctor_day(text, jsonb) from authenticated;
    grant execute on function public.doctor_day(text, jsonb) to authenticated; grant execute on function public.doctor_day(text, jsonb) to service_role`);
  await root(); await db.exec(read(MIG)); await assert.rejects(db.exec(read(MIG)), /تم تطبيق/); await db.exec('rollback').catch(() => {});

  const call = async (u, ap, v) => { await as(u); return (await q(`select public.nursing_smoking($1,$2) v`, [ap, v ? JSON.stringify(v) : null]))[0].v; };
  const file = async () => { await root(); return (await q(`select chronic_conditions c, updated_by u from public.patient_medical_profile where patient_id=$1`, [P.one]))[0]; };
  { const s = await sheet(); assert.equal(s.smoking.name, 'التدخين', 'the old tick is read'); const { smoking, ...rest } = s; assert.deepEqual(rest, before, 'the rest of the sheet is as before'); }
  assert.equal((await call(NURSE, AP.now)).smoking.name, 'التدخين'); assert.deepEqual((await file()).c, OLD, 'reading writes nothing');

  // ---- nobody else, no other visit
  for (const u of [U.today, U.doc, U.leads, U.arch, U.sup]) { await as(u); await refused(`select public.nursing_smoking($1,'{"status":"never"}')`, [AP.now], /للتمريض فقط/); await refused(`select public.nursing_smoking($1)`, [AP.now], /للتمريض فقط/); }
  await as(OTHER); await refused(`select public.nursing_smoking($1)`, [AP.now], /ليست من زيارات اليوم في قسمك/);
  for (const ap of [AP.old, id('7', 99)]) { await as(NURSE); await refused(`select public.nursing_smoking($1,'{"status":"never"}')`, [ap], /ليست من زيارات اليوم/); }
  for (const set of ["status = 'cancelled'", "status = 'no_show'", "source = 'sandbox'"]) { await root(); await db.exec(`update clinic_reception.appointments set ${set} where id='${AP.now}'`); await as(NURSE); await refused(`select public.nursing_smoking($1)`, [AP.now], /ليست من زيارات اليوم/); await root(); await db.exec(`update clinic_reception.appointments set status='arrived', source=null where id='${AP.now}'`); }
  await db.exec('set role anon'); await refused(`select public.nursing_smoking('${AP.now}')`, [], /permission denied/);
  for (const s of ['select 1 from clinic_reception.smoking_log', "select clinic_reception.doctor_day_before_smoking('list', null)", "update public.patient_medical_profile set chronic_conditions = '[]'"]) { await as(NURSE); await refused(s, [], /permission denied|row-level/).catch(async e => { if (!/update public/.test(s)) throw e; }); }
  assert.deepEqual((await file()).c, OLD, 'a direct update by the nurse changes nothing');

  // ---- the values
  for (const [v, re] of [[{}, /اختر/], [{ status: 'x' }, /اختر/], [{ status: 'current' }, /الكمية/], [{ status: 'current', per_day: 0 }, /1 إلى 200/], [{ status: 'current', per_day: 201 }, /1 إلى 200/], [{ status: 'current', per_day: '2x' }, /أرقام/], [{ status: 'current', per_day: 5, since_years: 101 }, /السنين/], [{ status: 'current', per_day: 5, kind: 'cigar' }, /النوع|نوع/]]) { await as(NURSE); await refused(`select public.nursing_smoking($1,$2)`, [AP.now, JSON.stringify(v)], re); }
  assert.deepEqual((await file()).c, OLD);

  // ---- recording: only the smoking entry, everything else word for word
  let r = await call(NURSE, AP.now, { status: 'current', per_day: 20, kind: 'cigarettes', since_years: 10, name: 'السكر', has: false, medication: 'x', recorded_by: U.today });
  assert.deepEqual([r.smoking.name, r.smoking.has, r.smoking.per_day, r.smoking.kind, r.smoking.since_years, r.smoking.medication, r.smoking.recorded_by, r.smoking.recorded_by_name], ['smoking', true, 20, 'cigarettes', 10, '', NURSE, 'ممرضة تجربة']);
  assert.ok(r.smoking.recorded_at);
  let f = await file(); assert.deepEqual(f.c.slice(0, 2), [OLD[0], OLD[2]]); assert.equal(f.c.length, 3, 'one smoking entry'); assert.equal(f.u, NURSE);
  assert.equal((await sheet()).smoking.per_day, 20);
  r = await call(NURSE, AP.now, { status: 'quit', per_day: 10 }); assert.deepEqual([r.smoking.has, r.smoking.status, r.smoking.per_day], [false, 'quit', 10]); assert.ok(!(await sheet()).chronic.includes('smoking'));
  r = await call(NURSE, AP.now, { status: 'never', per_day: 10, kind: 'shisha', since_years: 3 }); assert.deepEqual([r.smoking.has, r.smoking.per_day, r.smoking.kind, r.smoking.since_years], [false, null, null, null]);
  await root(); const log = await q(`select actor_id, before, after from clinic_reception.smoking_log order by id`); assert.equal(log.length, 3); assert.deepEqual(log[0].before, [OLD[1]]); assert.equal(log[2].after.status, 'never');
  // a patient with no profile yet gets one holding the smoking entry alone; a profile that is not a list is never overwritten
  await db.exec(`delete from public.patient_medical_profile where patient_id='${P.one}'`); await call(NURSE, AP.now, { status: 'never' }); assert.deepEqual((await file()).c.map(c => c.name), ['smoking']);
  await db.exec(`update public.patient_medical_profile set chronic_conditions='{"a":1}' where patient_id='${P.one}'`); await as(NURSE); await refused(`select public.nursing_smoking($1,'{"status":"never"}')`, [AP.now], /يحتاج مراجعة/); assert.deepEqual((await file()).c, { a: 1 });

  // ---- rollback: the previous doctor_day is back, the door is gone, the recorded rows stay
  await root(); await db.exec(`update public.patient_medical_profile set chronic_conditions='[]' where patient_id='${P.one}'`); await db.exec(read(RB));
  assert.deepEqual((await q(`select to_regprocedure('public.nursing_smoking(uuid,jsonb)') a, to_regprocedure('clinic_reception.doctor_day_before_smoking(text,jsonb)') b, (select count(*)::int from clinic_reception.smoking_log) n`))[0], { a: null, b: null, n: 4 });
  assert.ok(!('smoking' in await sheet()));
  // ---- the live dry-run runs whole and keeps nothing
  await root(); await db.exec("drop table clinic_reception.smoking_log"); const rows = (await db.exec(live)).filter(x => x.fields.some(c => c.name === 'result')).at(-1).rows;
  assert.deepEqual(rows.filter(x => x.result !== 'PASS'), []); assert.equal(rows.length, 10);
  assert.equal((await q(`select to_regprocedure('public.nursing_smoking(uuid,jsonb)') a`))[0].a, null);
  console.log('nursing-smoking-sql: ok'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 3).join('\n')); process.exit(1); });
