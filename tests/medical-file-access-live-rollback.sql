-- Live dry-run of 20261227160000_medical_file_access.sql. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept and nothing is sent.
-- Invented accounts, patients and rows only; no name, phone or content of a real person is read out. Real accounts are used in the L rows for ONE thing: how many rows of the two psychology tables each
-- of them counts before and after, and only totals by role are printed.
-- Output: ONE table, FAILURES FIRST. tests/medical-file-access-live-sql.cjs fails if the two bodies differ from the files, and runs this file on the real schema in PGlite.
begin;
savepoint medfile_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean); grant all on dry to public;
create temp table was(k text primary key, v text); insert into was select 'fn ' || f, md5(pg_get_functiondef(f::regprocedure)) from unnest(array['public.psychology_snapshot(uuid)', 'public.psychology_lookup(text)', 'public.psychology_command(text,jsonb,uuid)', 'public.patient_allergy_can(uuid,text)', 'public.rx_adherence(uuid,uuid,uuid)']) f;
insert into was select 'policies', md5(string_agg(concat_ws('|', tablename, policyname, permissive, cmd, roles::text, qual, with_check), E'\n' order by tablename, policyname)) from pg_policies where schemaname = 'public' and tablename like 'patient%';
create function pg_temp.act(p_uid uuid) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims', coalesce(json_build_object('sub', p_uid, 'role', 'authenticated')::text, ''), true); perform set_config('request.jwt.claim.sub', coalesce(p_uid::text, ''), true); end $$;
create function pg_temp.no(p_sql text) returns text language plpgsql as $$ declare n bigint; begin execute p_sql; get diagnostics n = row_count; return 'ok ' || n; exception when others then return sqlstate; end $$;
-- how many psychology rows every real account counts (a number per account, never printed)
create temp table seen(phase text, admin_id uuid, n bigint); grant all on seen to public;
create function pg_temp.look(p_phase text) returns void language plpgsql as $$ declare a record; c bigint; begin
  for a in select id, user_id from public.admins where active and user_id is not null loop
    perform pg_temp.act(a.user_id); set local role authenticated;
    select (select count(*) from public.patient_psychology_sessions) + (select count(*) from public.patient_psychology_profiles) into c;
    reset role; insert into seen values (p_phase, a.id, c);
  end loop; perform pg_temp.act(null); end $$;
select pg_temp.look('before');
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.medical_file_access_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.report_my_doctor_keys()') is null or to_regprocedure('public.patient_branch_ids()') is null or to_regprocedure('public.staff_bd_lo(date)') is null
     or to_regprocedure('clinic_reception.business_day(timestamptz)') is null or to_regclass('clinic_reception.provider_departments') is null
     or to_regprocedure('public.patient_allergy_can(uuid,text)') is null or to_regprocedure('public.rx_adherence(uuid,uuid,uuid)') is null
     or to_regprocedure('public.doctor_day_case_patient(uuid)') is null or to_regprocedure('psychcare.full_access(uuid)') is null then raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

-- what the rollback puts back: the four bodies patched below and the four psychology policies, exactly as found
create table public.medical_file_access_saved(kind text not null, name text not null, def text not null, primary key(kind, name));
alter table public.medical_file_access_saved enable row level security;
revoke all on public.medical_file_access_saved from public, anon, authenticated;
insert into public.medical_file_access_saved select 'function', f, pg_get_functiondef(f::regprocedure) from unnest(array['public.psychology_snapshot(uuid)', 'public.psychology_lookup(text)',
  'public.psychology_command(text,jsonb,uuid)', 'public.patient_allergy_can(uuid,text)', 'public.rx_adherence(uuid,uuid,uuid)']) f;
insert into public.medical_file_access_saved select 'policy', tablename || ' / ' || policyname, format('create policy %I on public.%I as %s for %s to %s%s%s', policyname, tablename, permissive, cmd,
    array_to_string(roles, ', '), ' using (' || qual || ')', ' with check (' || with_check || ')')
  from (select tablename, policyname, permissive, cmd, roles, qual, with_check from pg_policies where schemaname = 'public'
     and (tablename, policyname) in (('patient_psychology_profiles', 'psychology profiles write'), ('patient_psychology_sessions', 'psychology sessions write'))) p;
insert into public.medical_file_access_saved select 'policy', tablename || ' / ' || policyname, format('create policy %I on public.%I as %s for %s to %s using (%s)', policyname, tablename, permissive, cmd, array_to_string(roles, ', '), qual)
  from pg_policies where schemaname = 'public' and (tablename, policyname) in (('patient_psychology_profiles', 'psychology profiles read'), ('patient_psychology_sessions', 'psychology sessions read'));
do $$ begin if (select count(*) from public.medical_file_access_saved where kind = 'policy' and def is not null) <> 4 then raise exception 'سياسات الجلسات النفسية مش زي المتوقع — راجع'; end if; end $$;

-- ---------------------------------------------------------------- who is treating whom
create function clinic_reception.psychology_department(p text) returns boolean language sql immutable set search_path = pg_catalog as $$
  select coalesce(p, '') ~* '(^|[^ت])نفسي|psych' $$;   -- «النفسية والتخاطب», never «التنفسية»
revoke all on function clinic_reception.psychology_department(text) from public, anon, authenticated;

-- the patients the signed-in doctor treats; nobody else gets a row. p_psychology: only through a provider of the psychology department (or a psychology specialist's account)
create function public.my_treated_patients(p_psychology boolean default false) returns setof uuid
language plpgsql stable security definer set search_path = pg_catalog, public rows 300 as $$
declare me uuid := public.my_admin_id(); prov uuid[]; br uuid[]; lo timestamptz; hi timestamptz; spec boolean;
begin
  if me is null then return; end if;
  spec := public.has_role('psychology_specialist');
  if not ((spec and coalesce(p_psychology, false)) or public.has_role('sono_doctor') or coalesce((select a.has_archive_view_only from public.admins a where a.id = me), false)) then return; end if;
  select array_agg(pr.id) into prov from clinic_reception.providers pr join clinic_reception.workspaces w on w.id = pr.workspace_id
   where w.mode = 'live' and pr.doctor_key = any(array(select k from public.report_my_doctor_keys() k))
     and (not coalesce(p_psychology, false) or spec or clinic_reception.psychology_department(pr.department)
       or exists (select 1 from clinic_reception.provider_departments d where d.provider_id = pr.id and clinic_reception.psychology_department(d.department)));
  if prov is null then return; end if;
  br := public.patient_branch_ids();
  lo := public.staff_bd_lo(clinic_reception.business_day(now())); hi := public.staff_bd_lo(clinic_reception.business_day(now()) + 1);
  return query
    select p.id from public.patients p join (
      select rp.patient_id pid from clinic_reception.appointments a join clinic_reception.patients rp on rp.id = a.patient_id
       where a.provider_id = any(prov) and coalesce(a.source, '') <> 'sandbox' and a.status not in ('cancelled', 'no_show')
         and (a.status in ('arrived', 'completed') or a.arrived_at is not null or (a.starts_at >= lo and a.starts_at < hi))
      union
      select rp.patient_id from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id join clinic_reception.patients rp on rp.id = v.patient_id
       where o.provider_id = any(prov) and o.status <> 'cancelled') t on t.pid = p.id
     where br is null or p.branch_id = any(br);
end $$;
revoke all on function public.my_treated_patients(boolean) from public, anon;
grant execute on function public.my_treated_patients(boolean) to authenticated;   -- grant-decision: public.my_treated_patients — answers only for the caller; the policies below run it

-- ---------------------------------------------------------------- psychology content
create function public.psychology_archive_ok() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.can_manage_all_content() or ((public.has_archive_access() or public.has_archive_review_access())
    and (public.has_role('head_nursing') or not (public.has_role('reception') or public.has_role('customer_service')))) $$;
revoke all on function public.psychology_archive_ok() from public, anon;
grant execute on function public.psychology_archive_ok() to authenticated;   -- grant-decision: public.psychology_archive_ok — a yes / no about the caller

-- every psychology row of this patient / only the rows he wrote himself
create function psychcare.psychology_view(p uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p is not null and (public.psychology_archive_ok()
    or exists (select 1 from psychcare.requests where patient_id = p and requested_by = public.my_admin_id() and status = 'approved' and expires_at > now())
    or (public.has_archive_view_only() and public.is_assigned_doctor_for_patient(p))
    or p in (select public.my_treated_patients(true))) $$;
create function psychcare.psychology_own() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.has_role('psychology_specialist') or not (public.has_role('reception') or public.has_role('customer_service')) or public.psychology_archive_ok() $$;
revoke all on function psychcare.psychology_view(uuid) from public, anon, authenticated;
revoke all on function psychcare.psychology_own() from public, anon, authenticated;

drop policy "psychology profiles read" on public.patient_psychology_profiles;
create policy "psychology profiles read" on public.patient_psychology_profiles for select to authenticated
  using ((select public.psychology_archive_ok()) or patient_id in (select public.my_treated_patients(true)));
drop policy "psychology sessions read" on public.patient_psychology_sessions;
create policy "psychology sessions read" on public.patient_psychology_sessions for select to authenticated
  using ((select public.psychology_archive_ok()) or patient_id in (select public.my_treated_patients(true)));
drop policy "psychology profiles write" on public.patient_psychology_profiles;
create policy "psychology profiles write" on public.patient_psychology_profiles for all to authenticated
  using ((select public.psychology_archive_ok()) and (public.has_archive_access() or public.can_manage_all_content()))
  with check ((select public.psychology_archive_ok()) and (public.has_archive_access() or public.can_manage_all_content()));
drop policy "psychology sessions write" on public.patient_psychology_sessions;
create policy "psychology sessions write" on public.patient_psychology_sessions for all to authenticated
  using ((select public.psychology_archive_ok()) and (public.has_archive_access() or public.can_manage_all_content()))
  with check ((select public.psychology_archive_ok()) and (public.has_archive_access() or public.can_manage_all_content()));

-- ---------------------------------------------------------------- the treating doctor reads the file
do $$ declare t text; begin
  foreach t in array array['patient_medical_profile', 'patient_visits', 'patient_medical_reports', 'patient_echo_reports', 'patient_dental_reports', 'patient_physio_reports', 'patient_prescriptions',
      'patient_lab_requests', 'patient_radiology_requests', 'patient_nutrition_visits', 'patient_speech_profiles', 'patient_speech_sessions'] loop
    execute format('create policy "treating doctor read" on public.%I for select to authenticated using (patient_id in (select public.my_treated_patients()))', t);
  end loop;
end $$;
create policy "treating doctor read" on public.patient_files for select to authenticated
  using (category not in ('id_document', 'insurance') and patient_id in (select public.my_treated_patients()));
create policy "treating doctor read" on public.patient_development_assessments for select to authenticated
  using (case when assessment_kind = 'behavior' then patient_id in (select public.my_treated_patients(true)) else patient_id in (select public.my_treated_patients()) end);
do $$ declare x text[]; begin   -- the tables that hang on a report or a visit
  foreach x slice 1 in array array[['patient_echo_report_images', 'echo_report_id', 'patient_echo_reports'], ['patient_dental_report_images', 'dental_report_id', 'patient_dental_reports'],
      ['patient_physio_report_images', 'physio_report_id', 'patient_physio_reports'], ['patient_visit_medications', 'visit_id', 'patient_visits'],
      ['patient_nutrition_visit_files', 'visit_id', 'patient_nutrition_visits'], ['patient_nutrition_meal_completions', 'visit_id', 'patient_nutrition_visits'],
      ['patient_nutrition_daily_completions', 'visit_id', 'patient_nutrition_visits']] loop
    execute format('create policy "treating doctor read" on public.%I for select to authenticated using (exists (select 1 from public.%I x where x.id = %I and x.patient_id in (select public.my_treated_patients())))', x[1], x[3], x[2]);
  end loop;
end $$;
create policy "treating doctor read" on public.patient_medication_dose_completions for select to authenticated
  using (exists (select 1 from public.patient_visit_medications m join public.patient_visits v on v.id = m.visit_id where m.id = medication_id and v.patient_id in (select public.my_treated_patients())));

-- ---------------------------------------------------------------- the functions that answer around the policies: exact anchored patches
do $$
declare x text[]; d text; n int;
begin
  foreach x slice 1 in array array[
    ['public.psychology_snapshot(uuid)', $a$full_view boolean:=psychcare.full_access(p_patient);begin$a$,
      $b$full_view boolean:=psychcare.full_access(p_patient);psy_view boolean:=psychcare.psychology_view(p_patient);psy_own boolean:=psychcare.psychology_own();begin$b$],
    ['public.psychology_snapshot(uuid)', $a$if not(full_view or psychcare.own_patient(p_patient)) then$a$, $b$if not(full_view or psy_view or psychcare.own_patient(p_patient)) then$b$],
    ['public.psychology_snapshot(uuid)', $a$from psychcare.records r where patient_id=p_patient and(full_view or created_by=me))$a$,
      $b$from psychcare.records r where patient_id=p_patient and case when specialty='psychology' then psy_view or(psy_own and created_by=me) else full_view or created_by=me end)$b$],
    ['public.psychology_snapshot(uuid)', $a$from public.patient_psychology_profiles s where patient_id=p_patient and(full_view or created_by=me))$a$,
      $b$from public.patient_psychology_profiles s where patient_id=p_patient and(psy_view or(psy_own and created_by=me)))$b$],
    ['public.psychology_snapshot(uuid)', $a$from public.patient_psychology_sessions s where patient_id=p_patient and(full_view or created_by=me))$a$,
      $b$from public.patient_psychology_sessions s where patient_id=p_patient and(psy_view or(psy_own and created_by=me)))$b$],
    ['public.psychology_snapshot(uuid)', $a$,'full_view',full_view,$a$,
      $b$,'full_view',full_view,'psychology_view',psy_view,'psychology_hidden',not(psy_view or psy_own),'can_add',full_view or psychcare.own_patient(p_patient),$b$],
    ['public.psychology_lookup(text)', $a$'can_open',psychcare.full_access(p.id) or$a$, $b$'can_open',psychcare.full_access(p.id) or psychcare.psychology_view(p.id) or$b$],
    ['public.psychology_command(text,jsonb,uuid)', $a$ if p_payload->>'record_kind'='session' then$a$,
      $b$ if kind='psychology' and not psychcare.psychology_own() then raise exception 'حسابك مالوش صلاحية على الجلسات النفسية' using errcode='42501';end if;
 if p_payload->>'record_kind'='session' then$b$],
    ['public.patient_allergy_can(uuid,text)', $a$or public.can_access_leads() or public.can_manage_all_content() end$a$,
      $b$or public.can_access_leads() or public.can_manage_all_content() or p_patient in (select public.my_treated_patients()) end$b$],
    ['public.rx_adherence(uuid,uuid,uuid)', $a$public.can_access_leads() or public.is_assigned_doctor_for_patient(p_patient), false)$a$,
      $b$public.can_access_leads() or public.is_assigned_doctor_for_patient(p_patient) or p_patient in (select public.my_treated_patients()), false)$b$]
  ] loop
    d := pg_get_functiondef(x[1]::regprocedure);
    n := (length(d) - length(replace(d, x[2], ''))) / length(x[2]);
    if n <> 1 then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة) — راجع', x[1], n; end if;
    execute replace(d, x[2], x[3]);
  end loop;
end $$;

-- ---------------------------------------------------------------- what the screens ask
-- read_only = he opens this file only because he treats the patient; requests = today's case, so he may still write a prescription / lab / radiology request as before
create function public.patient_file_access(p_patient uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare scoped boolean; treats boolean; wider boolean; psych boolean; arch boolean;
begin
  if public.my_admin_id() is null or p_patient is null then return '{"treating": false, "read_only": false, "psychology": false, "behavior": false, "skills": false, "requests": false}'; end if;
  scoped := public.patient_branch_ids() is null or public.patient_in_scope(p_patient);
  treats := scoped and p_patient in (select public.my_treated_patients());
  psych := scoped and p_patient in (select public.my_treated_patients(true)); arch := scoped and (public.has_archive_access() or public.has_archive_review_access());
  wider := arch or public.can_access_leads() or public.is_assigned_doctor_for_patient(p_patient);
  return jsonb_build_object('treating', treats, 'read_only', treats and not wider,
    'psychology', psych or (scoped and public.psychology_archive_ok()), 'behavior', arch or psych, 'skills', arch or treats, 'requests', scoped and public.doctor_day_case_patient(p_patient));
end $$;
revoke all on function public.patient_file_access(uuid) from public, anon;
grant execute on function public.patient_file_access(uuid) to authenticated;   -- grant-decision: public.patient_file_access — yes / no answers about the caller, no patient data

-- «مرضاي»: the doctor's own patients, newest first; no phone
create function public.my_patient_files(p_search text default null) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.full_name, 'code', x.patient_code, 'age', x.age, 'last', x.last) order by x.last desc nulls last, x.full_name), '[]')
    from (select p.id, p.full_name, p.patient_code, p.age, (select max((a.starts_at at time zone 'Africa/Cairo')::date) from clinic_reception.patients rp join clinic_reception.appointments a on a.patient_id = rp.id
              join clinic_reception.providers pr on pr.id = a.provider_id
             where rp.patient_id = p.id and pr.doctor_key in (select public.report_my_doctor_keys()) and (a.status in ('arrived', 'completed') or a.arrived_at is not null)) last
        from public.patients p where p.id in (select public.my_treated_patients())
          and (nullif(btrim(coalesce(p_search, '')), '') is null or psychcare.name(p.full_name) like '%' || psychcare.name(p_search) || '%' or p.patient_code ilike '%' || btrim(p_search) || '%')
       order by last desc nulls last, p.full_name limit 50) x $$;
revoke all on function public.my_patient_files(text) from public, anon;
grant execute on function public.my_patient_files(text) to authenticated;   -- grant-decision: public.my_patient_files — the caller's own patients only

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
-- >>> END migration body <<<
select pg_temp.look('after');
create temp table moved as select b.admin_id, b.n was_n, x.n now_n, (a.role in ('reception', 'customer_service') or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('reception', 'customer_service'))) desk, a.role
  from seen b join seen x on x.admin_id = b.admin_id and x.phase = 'after' join public.admins a on a.id = b.admin_id where b.phase = 'before';
insert into dry select 'L1 real accounts that read fewer psychology rows: every one is reception / customer service', '0', count(*)::text, count(*) = 0 from moved where now_n < was_n and not desk;
insert into dry select 'L2 real accounts that read more psychology rows: every one is a doctor or a psychology specialist', '0', count(*)::text, count(*) = 0 from moved m where now_n > was_n and not exists (select 1 from public.admins a where a.id = m.admin_id
  and (a.role in ('sono_doctor', 'psychology_specialist') or a.has_archive_view_only or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('sono_doctor', 'psychology_specialist'))));
insert into dry select 'L3 accounts that stop reading, by role', 'INFO', coalesce(string_agg(role || ' ' || n, ', ' order by role), 'none'), null from (select role, count(*) n from moved where now_n < was_n group by role) z;
insert into dry select 'L4 accounts that start reading, by role', 'INFO', coalesce(string_agg(role || ' ' || n, ', ' order by role), 'none'), null from (select role, count(*) n from moved where now_n > was_n group by role) z;

-- ------------------------------------------------------------------ invented accounts, one patient treated, one not
create temp table who(k text primary key, uid uuid, aid uuid); grant select on who to public;
create function pg_temp.person(p_k text, p_role text, p_flag text default null, p_key text default null) returns void language plpgsql as $$ declare u uuid := gen_random_uuid(); a uuid; mail text := 'medfile-' || p_k || '-' || left(u::text, 8) || '@example.invalid'; begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', mail, now(), now());
  execute format('insert into public.admins(user_id, email, name, role, active%s) values ($1, $2, $3, $4, true%s) returning id', ', ' || quote_ident(p_flag), case when p_flag is not null then ', true' end) into a using u, mail, 'حساب تجربة', p_role;
  if p_key is not null then insert into clinic_people.people(admin_id, full_name, kind, doctor_key, created_by) values (a, 'طبيب تجربة', 'doctor', p_key, a); end if;
  if to_regclass('public.admin_branches') is not null then execute 'insert into public.admin_branches(admin_id, branch_id) select $1, public.default_branch_id() on conflict do nothing' using a; end if;
  insert into who values (p_k, u, a); end $$;
select pg_temp.person('reception', 'reception'), pg_temp.person('cs', 'customer_service'), pg_temp.person('reception_archive', 'reception', 'has_archive_access'), pg_temp.person('archive', 'page_manager', 'has_archive_access'),
  pg_temp.person('gm', 'general_manager'), pg_temp.person('head', 'head_nursing'), pg_temp.person('nurse', 'nursing'), pg_temp.person('doctor', 'sono_doctor', 'has_archive_view_only', 'medfile-t1'), pg_temp.person('other', 'sono_doctor', 'has_archive_view_only', 'medfile-t2'),
  pg_temp.person('psychiatrist', 'sono_doctor', null, 'medfile-t3'), pg_temp.person('psychologist', 'psychology_specialist', null, 'medfile-t4');
create temp table ids(k text primary key, id uuid); grant select on ids to public;
do $$ declare w uuid; br uuid; boss uuid := (select aid from who where k = 'gm'); p uuid; rp uuid; pr uuid; s uuid; ph text; i int; vis uuid; begin
  select x.id, x.branch_id into w, br from clinic_reception.workspaces x where x.mode = 'live' and x.branch_id = public.default_branch_id() order by x.created_at limit 1;
  if w is null then raise exception 'no live workspace of the default branch'; end if;
  insert into clinic_reception.services(workspace_id, code, name, department, price, minutes) values (w, 'MEDFILE-T', 'كشف تجربة', 'باطنة', 0, 20) returning id into s;
  for i in 1 .. 2 loop
    loop ph := '019' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'); exit when not exists (select 1 from public.patients q where psychcare.phone(q.phone) = psychcare.phone(ph)); end loop;
    insert into public.patients(full_name, phone, age, branch_id, created_by) values (case i when 1 then 'مريض تجربة أول' else 'مريض تجربة ثان' end, ph, 30, br, boss) returning id into p;
    insert into ids values ('p' || i, p); insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, created_by) values (w, p, 'MEDFILE-T' || i, 'مريض تجربة', boss) returning id into rp; insert into ids values ('rp' || i, rp);
    insert into public.patient_medical_profile(patient_id, chronic_conditions) values (p, '[]'); insert into public.patient_visits(patient_id, visit_date) values (p, now()); insert into public.patient_lab_requests(patient_id, report_date) values (p, current_date);
    insert into public.patient_prescriptions(patient_id, report_date, rx_text, created_by) values (p, current_date, 'تجربة', boss); insert into public.patient_speech_sessions(patient_id, session_number) values (p, 1);
    insert into public.patient_psychology_profiles(patient_id, created_by) values (p, boss); insert into public.patient_psychology_sessions(patient_id, session_number, specialist_notes, created_by) values (p, 1, 'تجربة', boss);
    insert into psychcare.records(patient_id, specialty, record_kind, data, created_by) values (p, 'psychology', 'session', '{}', boss), (p, 'speech', 'session', '{}', boss);
  end loop;
  for i in 1 .. 4 loop
    insert into clinic_reception.providers(workspace_id, name, doctor_key, department, branch) values (w, 'طبيب تجربة ' || (array['أ', 'ب', 'ج', 'د'])[i], 'medfile-t' || i, (array['باطنة', 'الصدر والأمراض التنفسية', 'النفسية والتخاطب', 'النفسية والتخاطب'])[i], 'تجربة') returning id into pr;
    insert into ids values ('pr' || i, pr);
    -- t2 never saw the patient: his booking was cancelled
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by) select w, id, pr, s, now() - interval '9 day' + i * interval '1 hour', now() - interval '9 day' + i * interval '1 hour' + interval '20 minute',
      case i when 2 then 'cancelled' else 'completed' end, boss from ids where k = 'rp1';
  end loop;
end $$;
create function pg_temp.reads(p_k text, p_table text, p_patient text default 'p1') returns text language plpgsql as $$ declare c text; pid uuid := (select id from ids where k = p_patient); begin
  perform pg_temp.act((select uid from who where k = p_k)); set local role authenticated;
  begin execute format('select count(*)::text from public.%I where patient_id = %L', p_table, pid) into c; exception when others then c := sqlstate; end;
  reset role; perform pg_temp.act(null); return c; end $$;
create function pg_temp.does(p_k text, p_sql text) returns text language plpgsql as $$ declare c text; begin
  perform pg_temp.act((select uid from who where k = p_k)); set local role authenticated; c := pg_temp.no(p_sql); reset role; perform pg_temp.act(null); return c; end $$;
create function pg_temp.ask(p_k text, p_sql text) returns text language plpgsql as $$ declare c text; begin
  perform pg_temp.act((select uid from who where k = p_k)); set local role authenticated; begin execute p_sql into c; exception when others then c := sqlstate; end; reset role; perform pg_temp.act(null); return c; end $$;
-- P: psychology, one row per role
insert into dry select 'P' || row_number() over () || ' ' || x.k || ' counts the psychology sessions of the patient', x.e, z, z = x.e from (values ('reception', '0'), ('cs', '0'), ('reception_archive', '0'), ('archive', '1'), ('gm', '1'), ('head', '1'), ('nurse', '0'),
  ('doctor', '0'), ('other', '0'), ('psychiatrist', '1'), ('psychologist', '1')) x(k, e), lateral (select pg_temp.reads(x.k, 'patient_psychology_sessions') z) y;
insert into dry select 'P12 the initial assessment too: reception, customer service, archive, psychiatrist', '0 0 1 1', z, z = '0 0 1 1' from (select concat_ws(' ', pg_temp.reads('reception', 'patient_psychology_profiles'), pg_temp.reads('cs', 'patient_psychology_profiles'), pg_temp.reads('archive', 'patient_psychology_profiles'), pg_temp.reads('psychiatrist', 'patient_psychology_profiles')) z) y;
insert into dry select 'P13 a patient he does not treat: psychiatrist, psychologist', '0 0', z, z = '0 0' from (select concat_ws(' ', pg_temp.reads('psychiatrist', 'patient_psychology_sessions', 'p2'), pg_temp.reads('psychologist', 'patient_psychology_sessions', 'p2')) z) y;
insert into dry select 'P14 reception keeps the rest: visits, prescriptions, lab requests, speech', '1 1 1 1', z, z = '1 1 1 1' from (select concat_ws(' ', pg_temp.reads('reception', 'patient_visits'), pg_temp.reads('reception', 'patient_prescriptions'), pg_temp.reads('reception', 'patient_lab_requests'), pg_temp.reads('reception', 'patient_speech_sessions')) z) y;
insert into dry select 'P15 the specialists'' window: reception with the archive flag sees speech only; the archive account both', '0 1 | 1 2', z, z = '0 1 | 1 2' from (select concat_ws(' ', a->>0, a->>1, '|', b->>0, b->>1) z from (select
  pg_temp.ask('reception_archive', q)::jsonb a, pg_temp.ask('archive', q)::jsonb b from (select format('select jsonb_build_array(jsonb_array_length(s->''psychology_sessions''), jsonb_array_length(s->''records'')) from public.psychology_snapshot(%L) s', id) q from ids where k = 'p1') f) g) y;
insert into dry select 'P16 reception with the archive flag cannot change or add a session', 'ok 0 42501', z, z = 'ok 0 42501' from (select concat_ws(' ', pg_temp.does('reception_archive', format('update public.patient_psychology_sessions set session_goal = ''x'' where patient_id = %L', id)),
  pg_temp.does('reception_archive', format('insert into public.patient_psychology_sessions(patient_id, session_number) values (%L, 9)', id))) z from ids where k = 'p1') y;
insert into dry select 'P17 the archive account still writes', 'ok 1', z, z = 'ok 1' from (select pg_temp.does('archive', format('update public.patient_psychology_sessions set session_goal = ''x'' where patient_id = %L', id)) z from ids where k = 'p1') y;
-- D: the treating doctor
insert into dry select 'D1 the treating doctor reads: health history, visits, prescriptions, lab requests, speech', '1 1 1 1 1', z, z = '1 1 1 1 1' from (select concat_ws(' ', pg_temp.reads('doctor', 'patient_medical_profile'), pg_temp.reads('doctor', 'patient_visits'), pg_temp.reads('doctor', 'patient_prescriptions'), pg_temp.reads('doctor', 'patient_lab_requests'), pg_temp.reads('doctor', 'patient_speech_sessions')) z) y;
insert into dry select 'D2 the same tables of a patient he does not treat', '0 0 0 0 0', z, z = '0 0 0 0 0' from (select concat_ws(' ', pg_temp.reads('doctor', 'patient_medical_profile', 'p2'), pg_temp.reads('doctor', 'patient_visits', 'p2'), pg_temp.reads('doctor', 'patient_prescriptions', 'p2'), pg_temp.reads('doctor', 'patient_lab_requests', 'p2'), pg_temp.reads('doctor', 'patient_speech_sessions', 'p2')) z) y;
insert into dry select 'D3 another doctor whose booking was cancelled reads nothing', '0 0 0', z, z = '0 0 0' from (select concat_ws(' ', pg_temp.reads('other', 'patient_medical_profile'), pg_temp.reads('other', 'patient_visits'), pg_temp.reads('other', 'patient_prescriptions')) z) y;
insert into dry select 'D4 read only: he cannot change a visit, delete a prescription or add a visit', 'ok 0 ok 0 42501', z, z = 'ok 0 ok 0 42501' from (select concat_ws(' ', pg_temp.does('doctor', format('update public.patient_visits set complaint = ''x'' where patient_id = %L', id)),
  pg_temp.does('doctor', format('delete from public.patient_prescriptions where patient_id = %L', id)), pg_temp.does('doctor', format('insert into public.patient_visits(patient_id, visit_date) values (%L, now())', id))) z from ids where k = 'p1') y;
insert into dry select 'D5 the patients table (phone, identity) stays closed to him', '0', z, z = '0' from (select pg_temp.ask('doctor', 'select count(*) from public.patients') z) y;
insert into dry select 'D6 what the screen is told', 'true true false', z, z = 'true true false' from (select pg_temp.ask('doctor', format('select concat_ws('' '', a->>''treating'', a->>''read_only'', a->>''psychology'') from public.patient_file_access(%L) a', id)) z from ids where k = 'p1') y;
insert into dry select 'D7 «مرضاي»: his one patient, no phone key', '1 false', z, z = '1 false' from (select pg_temp.ask('doctor', 'select jsonb_array_length(m) || '' '' || (m->0 ? ''phone'')::text from public.my_patient_files(null) m') z) y;
insert into dry select 'D8 allergy and adherence open for him, not for the other doctor', 'ok 1 ok 1 | 42501 42501', z, z = 'ok 1 ok 1 | 42501 42501' from (select concat_ws(' ', pg_temp.does('doctor', a), pg_temp.does('doctor', r), '|', pg_temp.does('other', a), pg_temp.does('other', r)) z from
  (select format('select public.patient_allergy_state(%L)', id) a, format('select public.rx_adherence(%L)', id) r from ids where k = 'p1') f) y;
insert into dry select 'G1 signed-out visitors run none of the new functions', 'false', z, z = 'false' from (select bool_or(has_function_privilege('anon', f, 'execute'))::text z from unnest(array['public.my_treated_patients(boolean)', 'public.psychology_archive_ok()', 'public.patient_file_access(uuid)', 'public.my_patient_files(text)']) f) y;
insert into dry select 'G2 the branch wall and the assistant wall are still on the psychology tables', '4', count(*)::text, count(*) = 4 from pg_policies where schemaname = 'public' and tablename in ('patient_psychology_sessions', 'patient_psychology_profiles') and permissive = 'RESTRICTIVE';
-- speed: the list of treated patients of every linked doctor account, the slowest one (a time and a count, no name)
create temp table took(ms numeric, n bigint);
do $$ declare u uuid; t timestamptz; c bigint; begin
  for u in select a.user_id from public.admins a join clinic_people.people p on p.admin_id = a.id where a.active and a.user_id is not null and p.doctor_key is not null loop
    perform pg_temp.act(u); t := clock_timestamp(); select count(*) into c from public.my_treated_patients(); insert into took values (round(extract(epoch from clock_timestamp() - t) * 1000, 1), c); end loop; perform pg_temp.act(null); end $$;
insert into dry select 'I1 the list of treated patients: accounts tried, slowest, longest list', 'INFO', count(*) || ' accounts, ' || coalesce(max(ms), 0) || ' ms, ' || coalesce(max(n), 0) || ' patients', null from took;
-- >>> BEGIN rollback body (verbatim) <<<
set local lock_timeout = '5s';
do $$ begin if to_regclass('public.medical_file_access_saved') is null then raise exception 'الملف 20261227160000 مش متطبق'; end if; end $$;
do $$ declare r record; begin
  for r in select tablename from pg_policies where schemaname = 'public' and policyname = 'treating doctor read' loop execute format('drop policy "treating doctor read" on public.%I', r.tablename); end loop;
  drop policy "psychology profiles read" on public.patient_psychology_profiles; drop policy "psychology profiles write" on public.patient_psychology_profiles;
  drop policy "psychology sessions read" on public.patient_psychology_sessions; drop policy "psychology sessions write" on public.patient_psychology_sessions;
  for r in select def from public.medical_file_access_saved order by kind, name loop execute r.def; end loop;
end $$;
drop function public.my_patient_files(text);
drop function public.patient_file_access(uuid);
drop function psychcare.psychology_view(uuid);
drop function psychcare.psychology_own();
drop function public.psychology_archive_ok();
drop function public.my_treated_patients(boolean);
drop function clinic_reception.psychology_department(text);
drop table public.medical_file_access_saved;
notify pgrst, 'reload schema';
-- >>> END rollback body <<<
insert into dry select 'R1 rollback: the patched functions are the previous ones', '5', count(*)::text, count(*) = 5 from was where k like 'fn %' and v = md5(pg_get_functiondef(substr(k, 4)::regprocedure));
insert into dry select 'R2 rollback: every policy of the patient tables is the previous one', 'same', case when v = z then 'same' else 'differs' end, v = z from was, (select md5(string_agg(concat_ws('|', tablename, policyname, permissive, cmd, roles::text, qual, with_check), E'\n' order by tablename, policyname)) z from pg_policies where schemaname = 'public' and tablename like 'patient%') y where k = 'policies';
select step, expected, actual, case when ok then 'PASS' when ok is null and expected = 'INFO' then 'INFO' else 'FAIL' end result from dry order by case when ok then 2 when ok is null and expected = 'INFO' then 1 else 0 end, step;
rollback;
