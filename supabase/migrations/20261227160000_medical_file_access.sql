-- «الملف الطبي: الدكتور المعالج يقراه، والاستقبال وخدمة العملاء ما يوصلوش للجلسات النفسية» (owner 2026-12-27). RIGHTS CHANGE — a draft until the owner's separate word.
--    Proposed on top of it, agreed by the medical reviewer 2026-12-27 and not yet by the owner: the same closing for speech therapy and behaviour modification, and for nursing accounts.
-- 1) The content of psychology (patient_psychology_profiles, patient_psychology_sessions), speech therapy (patient_speech_profiles, patient_speech_sessions), behaviour modification
--    (patient_development_assessments of the kind «behavior») and psychcare.records of the three specialties:
--      LOSES : accounts of reception / customer service / nursing — also when the account holds an archive flag — unless the account is also a manager or head nursing.
--      KEEPS : super admin, general manager, head nursing, archive accounts that are none of the three, a specialist on his own records or with an approved request.
--      GAINS : psychology and behaviour — the treating psychiatrist / psychology specialist of that patient; speech — the treating doctor (2 below). Read only.
--    The skills forms (the kind «skills») and uploaded files stay as they are.
--    Appointments, times, statuses, prices and payments are other tables and do not change.
-- 2) The treating doctor READS the medical file of his patient (one «treating doctor read» SELECT policy per table). Nothing gives him a new write.
--    Treating = the signed-in, active doctor account (doctor role or the doctor flag; a psychology specialist counts for psychology and behaviour records only), linked to a provider by the doctor key, in a live workspace, with that patient having
--      an appointment of today with him that is not cancelled / no-show, or any appointment with him that the patient attended, or a service order on him that is not cancelled.
--    Not given to him: phone and identity (public.patients gets no policy), identity / insurance documents, and psychology or behaviour records when he is not of that department.
-- 3) public.patient_file_access(patient): what the screens and the two file edge functions ask. public.my_patient_files(search): the doctor's own list, without phones.
-- Rollback: supabase/rollbacks/20261227160000_medical_file_access.rollback.sql · PGlite: tests/medical-file-access-sql.cjs · Live dry-run: tests/medical-file-access-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.medical_file_access_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.report_my_doctor_keys()') is null or to_regprocedure('public.patient_branch_ids()') is null or to_regprocedure('public.staff_bd_lo(date)') is null
     or to_regprocedure('clinic_reception.business_day(timestamptz)') is null or to_regclass('clinic_reception.provider_departments') is null
     or to_regprocedure('public.patient_allergy_can(uuid,text)') is null or to_regprocedure('public.rx_adherence(uuid,uuid,uuid)') is null
     or to_regprocedure('public.doctor_day_case_patient(uuid)') is null or to_regprocedure('psychcare.full_access(uuid)') is null then raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

-- what the rollback puts back: the bodies patched below and the policies replaced below (psychology, speech, development assessments), exactly as found
create table public.medical_file_access_saved(kind text not null, name text not null, def text not null, primary key(kind, name));
alter table public.medical_file_access_saved enable row level security;
revoke all on public.medical_file_access_saved from public, anon, authenticated;
insert into public.medical_file_access_saved select 'function', f, pg_get_functiondef(f::regprocedure) from unnest(array['public.psychology_snapshot(uuid)', 'public.psychology_lookup(text)',
  'public.psychology_command(text,jsonb,uuid)', 'public.patient_allergy_can(uuid,text)', 'public.rx_adherence(uuid,uuid,uuid)']) f;
insert into public.medical_file_access_saved select 'policy', tablename || ' / ' || policyname, format('create policy %I on public.%I as %s for %s to %s%s%s', policyname, tablename, permissive, cmd,
    array_to_string(roles, ', '), ' using (' || qual || ')', ' with check (' || with_check || ')')   -- a part the policy does not have is null = nothing written
  from pg_policies where schemaname = 'public' and (tablename, policyname) in (('patient_psychology_profiles', 'psychology profiles read'), ('patient_psychology_profiles', 'psychology profiles write'),
     ('patient_psychology_sessions', 'psychology sessions read'), ('patient_psychology_sessions', 'psychology sessions write'), ('patient_speech_profiles', 'speech profiles read'), ('patient_speech_profiles', 'speech profiles write'),
     ('patient_speech_sessions', 'speech sessions read'), ('patient_speech_sessions', 'speech sessions write'), ('patient_development_assessments', 'development assessments read'),
     ('patient_development_assessments', 'development assessments insert'), ('patient_development_assessments', 'development assessments update'));
do $$ begin if (select count(*) from public.medical_file_access_saved where kind = 'policy') <> 11 then raise exception 'سياسات الجلسات النفسية والتخاطب وتعديل السلوك مش زي المتوقع — راجع'; end if; end $$;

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

-- ---------------------------------------------------------------- the content of psychology, speech therapy and behaviour modification: one rule for the three
create function public.psychology_archive_ok() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.can_manage_all_content() or ((public.has_archive_access() or public.has_archive_review_access())
    and (public.has_role('head_nursing') or not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('nursing')))) $$;
revoke all on function public.psychology_archive_ok() from public, anon;
grant execute on function public.psychology_archive_ok() to authenticated;   -- grant-decision: public.psychology_archive_ok — a yes / no about the caller

-- every speech / behaviour row of this patient in the specialists' window (psychcare.full_access without the closed accounts) / every psychology row / only the rows he wrote himself
create function psychcare.specialty_view(p uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p is not null and (public.psychology_archive_ok()
    or exists (select 1 from psychcare.requests where patient_id = p and requested_by = public.my_admin_id() and status = 'approved' and expires_at > now())
    or (public.has_archive_view_only() and public.is_assigned_doctor_for_patient(p))) $$;
create function psychcare.psychology_view(p uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p is not null and (psychcare.specialty_view(p) or p in (select public.my_treated_patients(true))) $$;
create function psychcare.psychology_own() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.has_role('psychology_specialist') or not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('nursing')) or public.psychology_archive_ok() $$;
revoke all on function psychcare.specialty_view(uuid) from public, anon, authenticated;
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

-- speech therapy: the same rule. Whoever passed the old check and is not of the closed accounts passes this one
drop policy "speech profiles read" on public.patient_speech_profiles;
create policy "speech profiles read" on public.patient_speech_profiles for select to authenticated using ((select public.psychology_archive_ok()));
drop policy "speech sessions read" on public.patient_speech_sessions;
create policy "speech sessions read" on public.patient_speech_sessions for select to authenticated using ((select public.psychology_archive_ok()));
drop policy "speech profiles write" on public.patient_speech_profiles;
create policy "speech profiles write" on public.patient_speech_profiles for all to authenticated
  using ((select public.psychology_archive_ok()) and (public.has_archive_access() or public.can_manage_all_content()))
  with check ((select public.psychology_archive_ok()) and (public.has_archive_access() or public.can_manage_all_content()));
drop policy "speech sessions write" on public.patient_speech_sessions;
create policy "speech sessions write" on public.patient_speech_sessions for all to authenticated
  using ((select public.psychology_archive_ok()) and (public.has_archive_access() or public.can_manage_all_content()))
  with check ((select public.psychology_archive_ok()) and (public.has_archive_access() or public.can_manage_all_content()));
-- behaviour modification: only the rows of this kind; the skills forms keep the old check word for word
drop policy "development assessments read" on public.patient_development_assessments;
create policy "development assessments read" on public.patient_development_assessments for select to authenticated
  using ((public.has_archive_access() or public.has_archive_review_access()) and (assessment_kind = 'skills' or (select public.psychology_archive_ok())));
drop policy "development assessments insert" on public.patient_development_assessments;
create policy "development assessments insert" on public.patient_development_assessments for insert to authenticated
  with check (public.has_archive_access() and (assessment_kind = 'skills' or (select public.psychology_archive_ok())));
drop policy "development assessments update" on public.patient_development_assessments;
create policy "development assessments update" on public.patient_development_assessments for update to authenticated
  using (public.has_archive_access() and (assessment_kind = 'skills' or (select public.psychology_archive_ok())))
  with check (public.has_archive_access() and (assessment_kind = 'skills' or (select public.psychology_archive_ok())));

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
      $b$full_view boolean:=psychcare.full_access(p_patient);psy_view boolean:=psychcare.psychology_view(p_patient);spec_view boolean:=psychcare.specialty_view(p_patient);psy_own boolean:=psychcare.psychology_own();begin$b$],
    ['public.psychology_snapshot(uuid)', $a$if not(full_view or psychcare.own_patient(p_patient)) then$a$, $b$if not(full_view or psy_view or psychcare.own_patient(p_patient)) then$b$],
    ['public.psychology_snapshot(uuid)', $a$from psychcare.records r where patient_id=p_patient and(full_view or created_by=me))$a$,
      $b$from psychcare.records r where patient_id=p_patient and case when specialty='psychology' then psy_view or(psy_own and created_by=me) else spec_view or(psy_own and created_by=me) end)$b$],
    ['public.psychology_snapshot(uuid)', $a$from public.patient_psychology_profiles s where patient_id=p_patient and(full_view or created_by=me))$a$,
      $b$from public.patient_psychology_profiles s where patient_id=p_patient and(psy_view or(psy_own and created_by=me)))$b$],
    ['public.psychology_snapshot(uuid)', $a$from public.patient_psychology_sessions s where patient_id=p_patient and(full_view or created_by=me))$a$,
      $b$from public.patient_psychology_sessions s where patient_id=p_patient and(psy_view or(psy_own and created_by=me)))$b$],
    ['public.psychology_snapshot(uuid)', $a$from public.patient_speech_profiles s where patient_id=p_patient and(full_view or created_by=me))$a$,
      $b$from public.patient_speech_profiles s where patient_id=p_patient and(spec_view or(psy_own and created_by=me)))$b$],
    ['public.psychology_snapshot(uuid)', $a$from public.patient_speech_sessions s where patient_id=p_patient and(full_view or created_by=me))$a$,
      $b$from public.patient_speech_sessions s where patient_id=p_patient and(spec_view or(psy_own and created_by=me)))$b$],
    ['public.psychology_snapshot(uuid)', $a$and assessment_kind='behavior' and(full_view or created_by=me))$a$, $b$and assessment_kind='behavior' and(spec_view or(psy_own and created_by=me)))$b$],
    ['public.psychology_snapshot(uuid)', $a$,'full_view',full_view,$a$,
      $b$,'full_view',full_view,'psychology_view',psy_view,'psychology_hidden',not(psy_view or psy_own),'specialties_hidden',not(spec_view or psy_own),'can_add',psy_own and(full_view or psychcare.own_patient(p_patient)),$b$],
    ['public.psychology_lookup(text)', $a$'can_open',psychcare.full_access(p.id) or$a$, $b$'can_open',psychcare.full_access(p.id) or psychcare.psychology_view(p.id) or$b$],
    ['public.psychology_command(text,jsonb,uuid)', $a$ if p_payload->>'record_kind'='session' then$a$,
      $b$ if not psychcare.psychology_own() then raise exception 'حسابك مالوش صلاحية على سجلات النفسية والتخاطب وتعديل السلوك' using errcode='42501';end if;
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
declare scoped boolean; treats boolean; wider boolean; psych boolean; arch boolean; spec boolean;
begin
  if public.my_admin_id() is null or p_patient is null then return '{"treating": false, "read_only": false, "psychology": false, "speech": false, "behavior": false, "skills": false, "requests": false}'; end if;
  scoped := public.patient_branch_ids() is null or public.patient_in_scope(p_patient);
  treats := scoped and p_patient in (select public.my_treated_patients());
  psych := scoped and p_patient in (select public.my_treated_patients(true)); arch := scoped and (public.has_archive_access() or public.has_archive_review_access());
  spec := scoped and public.psychology_archive_ok();
  wider := arch or public.can_access_leads() or public.is_assigned_doctor_for_patient(p_patient);
  return jsonb_build_object('treating', treats, 'read_only', treats and not wider,
    'psychology', psych or spec, 'speech', treats or spec, 'behavior', (arch and spec) or psych, 'skills', arch or treats, 'requests', scoped and public.doctor_day_case_patient(p_patient));
end $$;
revoke all on function public.patient_file_access(uuid) from public, anon;
grant execute on function public.patient_file_access(uuid) to authenticated;   -- grant-decision: public.patient_file_access — yes / no answers about the caller, no patient data

-- «حالاتي»: the doctor's own patients, newest first; no phone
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
commit;
