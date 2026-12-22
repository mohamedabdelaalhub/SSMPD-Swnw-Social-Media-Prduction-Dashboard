-- Live dry-run of 20261222320000_rx_adherence.sql (what the patient did with his prescription). ONE transaction ending in ROLLBACK, run as postgres; nothing is kept.
-- Needs 20261222300000_rx_portal_doses and 20261222310000_rx_form_context on the server (before that: tests/rx-adherence-with-parts-live-rollback.sql). Only invented rows made here are written; no real patient or doctor is
-- read out. «Today's case» is answered for the invented patient only, inside this transaction.
-- Output: ONE table, FAILURES FIRST. tests/rx-adherence-live-sql.cjs fails if the two bodies differ from the files, and runs this file on PGlite.
begin;
savepoint rx_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean); grant all on dry to public;
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.rx_form_context(uuid,uuid)') is null or to_regprocedure('public.visit_medication_doses(uuid)') is null then
    raise exception 'طبّق 20261222300000_rx_portal_doses ثم 20261222310000_rx_form_context أولًا'; end if;
end $$;

create or replace function public.rx_adherence(p_patient uuid, p_rx uuid default null, p_visit uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v_now timestamp := public.rx_now(); today date := public.rx_now()::date; is_case boolean; out_v jsonb;
begin
  if me is null then raise exception 'سجّل الدخول أولًا' using errcode = '42501'; end if;
  is_case := coalesce(public.doctor_day_case_patient(p_patient), false);
  if not coalesce(is_case or public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads() or public.is_assigned_doctor_for_patient(p_patient), false)
     or not public.instinct_not_ai() or (public.patient_branch_ids() is not null and not public.patient_in_scope(p_patient)) then
    raise exception 'لا يمكنك عرض جرعات هذا المريض' using errcode = '42501'; end if;

  with src as (
    select i.id, 'rx'::text src, p.id grp, p.report_date dt, p.created_at made, p.doctor_name doctor, i.kind, i.name, i.per_day
      from public.patient_rx_items i join public.patient_prescriptions p on p.id = i.prescription_id
     where p.patient_id = p_patient and p_visit is null and (p_rx is null or p.id = p_rx)
    union all
    select m.id, 'visit', t.id, t.visit_date, t.created_at, t.doctor_name, 'drug', concat_ws(' ', m.medicine_name, m.strength), null
      from public.patient_visit_medications m join public.patient_visits t on t.id = m.visit_id
     where t.patient_id = p_patient and p_rx is null and (p_visit is null or t.id = p_visit)),
  d as (select src.*, x.at, x.occ, x.status, case src.kind when 'drug' then x.at <= v_now else x.at::date < today end due from src, lateral (
          select at, occ, status from public.rx_item_doses(src.id) where src.src = 'rx'
          union all select at, null, status from public.visit_medication_doses(src.id) where src.src = 'visit') x),
  pick as (select d.src, d.grp, d.dt, d.doctor from d group by d.src, d.grp, d.dt, d.made, d.doctor order by bool_or(d.due) desc, d.dt desc, d.made desc, d.grp limit 1),
  z as (select d.* from d join pick using (src, grp))
  select jsonb_build_object('src', k.src, 'id', k.grp, 'date', k.dt, 'doctor', k.doctor,
      'visible', not exists (select 1 from public.patient_portal_visibility v where v.entity_type = case k.src when 'rx' then 'prescription' else 'visit' end
                               and v.entity_id = k.grp and v.portal_status in ('hidden', 'internal')),
      'can_edit', k.src = 'rx' and coalesce(public.has_archive_access() or public.can_manage_all_content() or public.is_assigned_doctor_for_patient(p_patient)
                               or (select p.created_by = me from public.patient_prescriptions p where p.id = k.grp), false),
      'total', (select count(*) from z where kind = 'drug'),
      'drugs', (select jsonb_build_object('due', count(*), 'taken', count(*) filter (where status = 'taken'), 'missed', count(*) filter (where status = 'missed'),
                  'unrecorded', count(*) filter (where status is null)) from z where kind = 'drug' and due),
      'exercises', (select jsonb_build_object('due', count(*), 'done', count(*) filter (where status = 'taken')) from z where kind = 'exercise' and due),
      'older', exists (select 1 from z where due and at < today - 29),
      'doses', coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'name', name, 'day', at::date, 'time', case when kind = 'drug' then to_char(at, 'HH24:MI') end,
                  'occ', occ, 'of', per_day, 'status', status) order by at::date desc, kind, at, name, occ) from z where due and at >= today - 29), '[]'::jsonb))
    into out_v from pick k;

  return coalesce(out_v, '{}'::jsonb) || jsonb_build_object('now', to_char(v_now, 'YYYY-MM-DD"T"HH24:MI'),
    'portal_active', exists (select 1 from public.patient_account_access x join public.patient_accounts a on a.id = x.account_id
        where x.patient_id = p_patient and a.status = 'active' and a.activation_completed_at is not null
          and x.verification_status = 'approved' and x.revoked_at is null and (x.expires_at is null or x.expires_at > now())),
    'nutrition', exists (select 1 from public.patient_nutrition_visits n where n.patient_id = p_patient and jsonb_typeof(n.meals) = 'array' and jsonb_array_length(n.meals) > 0));
end $$;
revoke all on function public.rx_adherence(uuid, uuid, uuid) from public, anon;
grant execute on function public.rx_adherence(uuid, uuid, uuid) to authenticated;

-- >>> END migration body <<<
insert into dry select 'A1 anon cannot run it, staff can', 'false true', x, x = 'false true' from (select has_function_privilege('anon', 'public.rx_adherence(uuid,uuid,uuid)', 'execute')::text || ' ' || has_function_privilege('authenticated', 'public.rx_adherence(uuid,uuid,uuid)', 'execute')::text x) z;
create function pg_temp.act(p_uid uuid) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims', coalesce(json_build_object('sub', p_uid, 'role', 'authenticated')::text, ''), true); perform set_config('request.jwt.claim.sub', coalesce(p_uid::text, ''), true); end $$;
create function pg_temp.no(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'ALLOWED'; exception when others then return sqlstate || ' ' || sqlerrm; end $$;
-- An invented patient the way the live guards want it: a name of letters only, an age, and a phone nobody has («019» is no operator's prefix). The branch is given
-- here because it can never change afterwards.
create function pg_temp.patient(p_name text, p_branch uuid) returns uuid language plpgsql as $$ declare ph text; r uuid; begin
  loop ph := '019' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'); exit when not exists (select 1 from public.patients p where psychcare.phone(p.phone) = psychcare.phone(ph)); end loop;
  insert into public.patients(full_name, phone, age, branch_id, created_by) values (p_name, ph, 30, p_branch, public.my_admin_id()) returning id into r; return r; end $$;
create or replace function public.doctor_day_case_patient(p_patient uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p_patient is not null and p_patient = nullif(current_setting('t.case', true), '')::uuid and auth.uid() = nullif(current_setting('t.doc', true), '')::uuid $$;
do $$
declare boss uuid; boss_admin uuid; doc uuid; doc_admin uuid; sup uuid; p1 uuid; p2 uuid; rx uuid; it uuid; ex uuid; v uuid; vm uuid; js jsonb; x text; br uuid[]; home uuid; d date := public.rx_now()::date; n int;
begin
  select xr_a.id, xr_a.user_id into boss_admin, boss from public.admins xr_a where xr_a.active and xr_a.role = 'super_admin' and xr_a.user_id is not null order by xr_a.created_at, xr_a.id limit 1;
  if boss is null then raise exception 'no super_admin account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'sono_doctor', signed in, no privileged extra role, no archive access of his own
  select xr_a.id, xr_a.user_id into doc_admin, doc from public.admins xr_a
   where xr_a.active and xr_a.role = 'sono_doctor' and xr_a.user_id is not null and not coalesce(xr_a.has_archive_access, false)
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if doc is null then insert into dry values ('D0 a plain doctor account', 'one', 'none: the doctor steps were not run', false); end if;
  -- the patients belong to the doctor's branch; a manager who is looking at another branch sees all of them for this transaction only
  perform pg_temp.act(doc); br := case when doc is not null then public.patient_branch_ids() end; home := coalesce(br[1], public.default_branch_id());
  perform pg_temp.act(boss); if public.patient_branch_ids() is not null and not (home = any(public.patient_branch_ids())) then delete from public.admin_active_branch where admin_id = boss_admin; end if;
  p1 := pg_temp.patient('مريض اختبار تراجع التزام أول', home); p2 := pg_temp.patient('مريض اختبار تراجع التزام ثان', home);
  insert into public.patient_prescriptions(patient_id, created_by, rx_text) values (p1, boss_admin, 'نص تجريبي') returning id into rx;
  -- a course that started 3 days ago: midnight every day, 10 days; and an exercise twice a day
  insert into public.patient_rx_items(prescription_id, line_id, kind, name, freq, days, times, per_day, course_start, course_end, dose_from)
    values (rx, gen_random_uuid(), 'drug', 'Demo Drug A', 'd1', 10, '{00:00}', 1, d - 3, d + 7, d - 3) returning id into it;
  insert into public.patient_rx_items(prescription_id, line_id, kind, name, freq, days, per_day, course_start, course_end, dose_from)
    values (rx, gen_random_uuid(), 'exercise', 'تمرين تجريبي', 'd2', 10, 2, d - 3, d + 7, d - 3) returning id into ex;
  insert into public.patient_rx_dose_records(item_id, dose_key, scheduled_at, status) values
    (it, to_char(d - 3, 'YYYY-MM-DD') || 'T00:00', d - 3, 'taken'), (it, to_char(d - 2, 'YYYY-MM-DD') || 'T00:00', d - 2, 'missed'), (ex, to_char(d - 1, 'YYYY-MM-DD') || '#1', d - 1, 'taken');

  set local role authenticated; js := public.rx_adherence(p1); reset role;
  insert into dry values ('B1 only doses already due, three separate counts', '10: due 4, taken 1, missed 1, unrecorded 2', format('%s: due %s, taken %s, missed %s, unrecorded %s', js->>'total', js#>>'{drugs,due}', js#>>'{drugs,taken}', js#>>'{drugs,missed}', js#>>'{drugs,unrecorded}'),
    js->>'total' = '10' and js->'drugs' = '{"due":4,"taken":1,"missed":1,"unrecorded":2}');
  insert into dry values ('B2 exercises up to yesterday', '1 of 6', (js#>>'{exercises,done}') || ' of ' || (js#>>'{exercises,due}'), js->'exercises' = '{"due":6,"done":1}');
  insert into dry values ('B3 no portal account is said', 'false', js->>'portal_active', js->>'portal_active' = 'false');
  -- a visit with medicines, for the second patient
  insert into public.patient_visits(patient_id, doctor_name) values (p2, 'طبيب تجربة') returning id into v;
  insert into public.patient_visit_medications(visit_id, medicine_name, frequency_hours, duration_days, start_date, start_time) values (v, 'Demo Drug V', 24, 5, d - 1, time '00:00') returning id into vm;
  set local role authenticated; js := public.rx_adherence(p2, null, v); reset role;
  insert into dry values ('B4 a visit''s medicines', 'visit 5 2', (js->>'src') || ' ' || (js->>'total') || ' ' || (js#>>'{drugs,due}'), js->>'src' = 'visit' and js->>'total' = '5' and js#>>'{drugs,due}' = '2');
  if doc is not null then
    perform pg_temp.act(doc); set local role authenticated;
    x := pg_temp.no(format('select public.rx_adherence(%L)', p1)); reset role; insert into dry values ('D1 a doctor, a patient who is not his', '42501', x, x like '42501%');
    perform set_config('t.case', p1::text, true); perform set_config('t.doc', doc::text, true); set local role authenticated;
    js := public.rx_adherence(p1);
    insert into dry values ('D2 the doctor of today''s case sees the counts, not an edit button for somebody else''s prescription', '4 false', (js#>>'{drugs,due}') || ' ' || (js->>'can_edit'), js#>>'{drugs,due}' = '4' and js->>'can_edit' = 'false');
    js := public.rx_adherence(p1, null, v); insert into dry values ('D3 another patient''s visit by its id', 'nothing', coalesce(js->>'id', 'nothing'), js->>'id' is null);
    x := pg_temp.no(format('select public.rx_adherence(%L)', p2)); reset role; insert into dry values ('D4 the other patient', '42501', x, x like '42501%');
    perform set_config('t.case', '', true);
  end if;
  select xr_a.user_id into sup from public.admins xr_a where xr_a.active and xr_a.role = 'system_supervisor' and xr_a.user_id is not null
    and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner')) order by xr_a.created_at, xr_a.id limit 1;
  if sup is null then insert into dry values ('S1 read-only supervisor', 'answers or is refused, writes nothing', 'no such account (not tested)', true);
  else perform pg_temp.act(sup); set local role authenticated; x := pg_temp.no(format('select public.rx_adherence(%L)', p1)); reset role;
    insert into dry values ('S1 read-only supervisor', 'answers or is refused', x, x = 'ALLOWED' or x like '42501%'); end if;
  perform pg_temp.act(null);
end $$;
-- >>> BEGIN rollback body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';
drop function if exists public.rx_adherence(uuid, uuid, uuid);
-- >>> END rollback body <<<
insert into dry select 'R1 rollback: the function is gone', '0', count(*)::text, count(*) = 0 from pg_proc where proname = 'rx_adherence';
select step, expected, actual, case when ok then 'PASS' else 'FAIL' end result from dry order by coalesce(ok, false), step;
rollback;
