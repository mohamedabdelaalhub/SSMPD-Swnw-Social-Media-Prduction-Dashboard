-- Live dry-run of 20261221300000_doctor_day_actions.sql («عيادتي النهارده»). ONE transaction ending in ROLLBACK, run as postgres; nothing is
-- kept. No patient data is read or printed, no call / start / finish is executed (no queue change, no WhatsApp): every action check uses a
-- random appointment id, so it can only be refused. Output: ONE table, FAILURES FIRST.
-- Calls run AS real accounts (set local role authenticated + jwt sub; docs/LIVE-TESTS.md plain-admin pick):
--   a linked sono_doctor (clinic_people.people.doctor_key), a plain nursing account, a plain reception account.
--   D1 before: public.doctor_day does not exist            D2 after: the journey call rule was patched in exactly one function
--   D3 doctor: list answers (linked = true, counts only)   D4 doctor: «patient» of a random appointment refused (42501, not his)
--   D5 doctor: journey «call» on a random appointment refused by the role rules (not his patient)
--   D6 doctor: «priority» still refused (only «call» was opened, and only for own patients)
--   D7 nursing: journey «call» passes the role rules as before (refused later by the random workspace, not by «ليس لديك صلاحية»)
--   D8 reception: same as D7            D9 nursing: doctor_day «patient» refused (not a doctor's own case)
--   D10 doctor: lab request insert for a random patient refused by RLS    D11 four «doctor day» policies exist
--   D12 anon cannot execute public.doctor_day; authenticated can; the helper clinic_reception.doctor_day_own is not granted
begin;
savepoint dd_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean);
insert into dry select 'D1 before: public.doctor_day absent', 'null', coalesce(to_regprocedure('public.doctor_day(text,jsonb)')::text, 'null'),
  to_regprocedure('public.doctor_day(text,jsonb)') is null;
-- >>> BEGIN migration body (verbatim, without begin/commit/notify) <<<
do $$ begin
  if to_regclass('clinic_reception.doctor_day_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.report_my_doctor_keys()') is null or to_regprocedure('public.report_workspaces(uuid)') is null then
    raise exception 'طبّق «حالاتي اليوم» (20261120180000) الأول'; end if;
  if to_regprocedure('clinic_reception.business_day(timestamptz)') is null or to_regprocedure('public.staff_bd_lo(date)') is null then
    raise exception 'طبّق يوم العمل (20261127340000) وتارجت الموظفين (20261201200000) الأول'; end if;
  if to_regprocedure('public.clinic_reception_journey_command(uuid,text,jsonb,uuid)') is null then raise exception 'رحلة المريض مش موجودة'; end if;
  if to_regclass('clinic_reception.visit_triage') is null or to_regprocedure('clinic_reception.visit_to_collect(uuid)') is null then
    raise exception 'الفحص قبل الكشف أو التحصيل عند الوصول مش متطبقين'; end if;
  if to_regclass('public.patient_lab_requests') is null or to_regclass('public.patient_radiology_requests') is null then
    raise exception 'جداول طلب التحاليل / الأشعة مش موجودة'; end if;
end $$;

create table clinic_reception.doctor_day_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.doctor_day_saved_defs enable row level security;
revoke all on clinic_reception.doctor_day_saved_defs from public, anon, authenticated;

-- ---------------------------------------------------------------- the doctor's note of a visit
create table clinic_reception.doctor_visit_notes(
  appointment_id uuid primary key references clinic_reception.appointments(id) on delete cascade,
  workspace_id uuid not null,
  patient_id uuid not null references clinic_reception.patients(id),
  note text not null default '' check (length(note) <= 2000),
  diagnosis text not null default '' check (length(diagnosis) <= 500),
  author_id uuid not null references public.admins(id),
  revision int not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index doctor_visit_notes_patient_idx on clinic_reception.doctor_visit_notes(patient_id, created_at desc);
alter table clinic_reception.doctor_visit_notes enable row level security;
revoke all on clinic_reception.doctor_visit_notes from public, anon, authenticated;

create table clinic_reception.doctor_visit_notes_log(
  id bigint generated always as identity primary key,
  appointment_id uuid not null,
  actor_id uuid references public.admins(id),
  revision int not null,
  note text,
  diagnosis text,
  at timestamptz not null default now()
);
create index doctor_visit_notes_log_appt_idx on clinic_reception.doctor_visit_notes_log(appointment_id, at);
alter table clinic_reception.doctor_visit_notes_log enable row level security;
revoke all on clinic_reception.doctor_visit_notes_log from public, anon, authenticated;

-- ---------------------------------------------------------------- helpers (not granted)
-- An appointment of TODAY (work day) of a doctor linked to the caller, live workspace, not cancelled, not sandbox.
create function clinic_reception.doctor_day_own(p_appointment uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select p_appointment is not null and exists (
    select 1 from clinic_reception.appointments a
      join public.report_workspaces(null) w on w.workspace_id = a.workspace_id
      join clinic_reception.providers pr on pr.id = a.provider_id
     where a.id = p_appointment
       and pr.doctor_key = any(array(select k from public.report_my_doctor_keys() k))
       and a.starts_at >= public.staff_bd_lo(clinic_reception.business_day(now()))
       and a.starts_at < public.staff_bd_lo(clinic_reception.business_day(now()) + 1)
       and a.status <> 'cancelled' and coalesce(a.source, '') <> 'sandbox')
$$;
revoke all on function clinic_reception.doctor_day_own(uuid) from public, anon, authenticated;

-- The archive patient (public.patients) has a booking of TODAY with a doctor linked to the caller.
create function public.doctor_day_case_patient(p_patient uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select p_patient is not null and exists (
    select 1 from clinic_reception.appointments a
      join clinic_reception.patients rp on rp.id = a.patient_id
     where rp.patient_id = p_patient and clinic_reception.doctor_day_own(a.id))
$$;
revoke all on function public.doctor_day_case_patient(uuid) from public, anon;
grant execute on function public.doctor_day_case_patient(uuid) to authenticated;   -- used inside RLS policies

-- ---------------------------------------------------------------- the RPC
create function public.doctor_day(p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  me uuid := public.my_admin_id();
  p jsonb := coalesce(p_payload, '{}');
  v_keys text[];
  v_day date;
  lo timestamptz; hi timestamptz;
  a clinic_reception.appointments;
  rp clinic_reception.patients;
  t clinic_reception.visit_triage;
  n clinic_reception.doctor_visit_notes;
  appt uuid;
  tok uuid;
  v jsonb;
  allergies text;
  chronic jsonb;
  note_txt text; diag_txt text;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'يرجى تسجيل الدخول' using errcode = '42501'; end if;
  select coalesce(array_agg(k), '{}') into v_keys from public.report_my_doctor_keys() k;
  v_day := clinic_reception.business_day(now());
  lo := public.staff_bd_lo(v_day); hi := public.staff_bd_lo(v_day + 1);

  if p_action = 'list' then
    with ap as (
      select a2.id, a2.workspace_id, a2.starts_at, a2.status, a2.arrived_at, rp2.name pname, rp2.file_no, s.name service,
             vs.id visit_id, vs.opened_at, vs.status visit_status,
             (select q.status from clinic_reception.queue_entries q where q.appointment_id = a2.id order by q.ticket_date desc limit 1) qstatus,
             (select tr.status from clinic_reception.visit_triage tr where tr.appointment_id = a2.id) triage
        from clinic_reception.appointments a2
        join public.report_workspaces(null) w on w.workspace_id = a2.workspace_id
        join clinic_reception.providers pr on pr.id = a2.provider_id
        join clinic_reception.patients rp2 on rp2.id = a2.patient_id
        left join clinic_reception.services s on s.id = a2.service_id
        left join clinic_reception.visits vs on vs.appointment_id = a2.id
       where pr.doctor_key = any(v_keys) and a2.starts_at >= lo and a2.starts_at < hi
         and a2.status <> 'cancelled' and coalesce(a2.source, '') <> 'sandbox'),
    x as (
      select ap.*, case
               when ap.status = 'no_show' or ap.qstatus = 'no_show' then 'no_show'
               when ap.visit_status = 'completed' or ap.status = 'completed' or ap.qstatus = 'completed' then 'done'
               when ap.qstatus = 'in_service' then 'in_visit'
               when ap.qstatus = 'on_hold' then 'on_hold'
               when ap.qstatus = 'called' then 'called'
               when ap.status = 'arrived' or ap.qstatus = 'waiting' or ap.visit_id is not null then 'waiting'
               else 'booked' end state
        from ap)
    select jsonb_build_object(
      'day', v_day,
      'linked', coalesce(array_length(v_keys, 1), 0) > 0,
      'doctor', (select coalesce(nullif(name, ''), '') from public.admins where id = me),
      'rows', coalesce((select jsonb_agg(jsonb_build_object(
                'appointment_id', x.id, 'workspace_id', x.workspace_id,
                'time', to_char(x.starts_at at time zone 'Africa/Cairo', 'HH24:MI'),
                'patient', split_part(btrim(coalesce(x.pname, '')), ' ', 1), 'file_no', x.file_no, 'service', x.service, 'state', x.state,
                'arrived', to_char(x.arrived_at at time zone 'Africa/Cairo', 'HH24:MI'),
                'wait_min', case when x.arrived_at is not null and x.state in ('waiting','called','on_hold')
                                 then round(extract(epoch from now() - x.arrived_at) / 60)::int end,
                'paid', case when x.visit_id is null then false else clinic_reception.visit_to_collect(x.visit_id) = 0 end,
                'triage', coalesce(x.triage, 'none'))
                order by x.starts_at) from x), '[]'::jsonb),
      'totals', (select jsonb_build_object('booked', count(*) filter (where x.state = 'booked'),
                'waiting', count(*) filter (where x.state in ('waiting','called','on_hold')),
                'in_visit', count(*) filter (where x.state = 'in_visit'), 'done', count(*) filter (where x.state = 'done'),
                'no_show', count(*) filter (where x.state = 'no_show')) from x))
      into v;
    return v;
  end if;

  -- every other action is about ONE own appointment of today
  begin appt := nullif(p->>'appointment_id', '')::uuid; exception when others then appt := null; end;
  if not clinic_reception.doctor_day_own(appt) then
    raise exception 'هذه الحالة ليست من حالاتك اليوم' using errcode = '42501'; end if;
  select * into a from clinic_reception.appointments where id = appt;
  select * into rp from clinic_reception.patients where id = a.patient_id;

  if p_action = 'patient' then
    select * into t from clinic_reception.visit_triage where appointment_id = a.id;
    allergies := coalesce(nullif(btrim(t.allergies), ''), (
      select nullif(btrim(t2.allergies), '') from clinic_reception.visit_triage t2
       where t2.patient_id = rp.id and nullif(btrim(t2.allergies), '') is not null order by t2.updated_at desc limit 1));
    select coalesce(jsonb_agg(distinct c), '[]'::jsonb) into chronic from (
      select x->>'name' c from public.patient_medical_profile mp, jsonb_array_elements(coalesce(mp.chronic_conditions, '[]'::jsonb)) x
       where mp.patient_id = rp.patient_id and lower(coalesce(x->>'has', '')) in ('true','yes','1','نعم') and nullif(btrim(x->>'name'), '') is not null
      union
      select unnest(coalesce(t.chronic_diseases, '{}'))) z where nullif(btrim(c), '') is not null;
    select * into n from clinic_reception.doctor_visit_notes where appointment_id = a.id;
    return jsonb_build_object(
      'appointment_id', a.id, 'archive_patient_id', rp.patient_id,
      'patient', split_part(btrim(coalesce(rp.name, '')), ' ', 1), 'full_name', rp.name, 'file_no', rp.file_no,
      'triage', case when t.appointment_id is null then null else jsonb_build_object(
                  'status', t.status, 'bp_sys', t.bp_sys, 'bp_dia', t.bp_dia, 'pulse', t.pulse, 'temp_c', t.temp_c, 'spo2', t.spo2,
                  'weight_kg', t.weight_kg, 'sugar_mgdl', t.sugar_mgdl, 'chief_complaint', t.chief_complaint,
                  'chronic_meds', t.chronic_meds, 'surgery_note', t.surgery_note, 'nursing_note', t.nursing_note,
                  'recorded_at', t.recorded_at) end,
      'allergies', allergies,
      'chronic', chronic,
      'visits', coalesce((select jsonb_agg(jsonb_build_object('day', to_char(y.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'),
                  'service', y.service, 'doctor', y.doctor, 'diagnosis', y.diagnosis) order by y.starts_at desc)
                  from (select a3.starts_at, s3.name service, pr3.name doctor, nullif(dn.diagnosis, '') diagnosis
                          from clinic_reception.appointments a3
                          join clinic_reception.providers pr3 on pr3.id = a3.provider_id
                          left join clinic_reception.services s3 on s3.id = a3.service_id
                          left join clinic_reception.doctor_visit_notes dn on dn.appointment_id = a3.id
                         where a3.patient_id = rp.id and a3.id <> a.id and a3.starts_at < a.starts_at
                           and a3.status not in ('cancelled','no_show') and coalesce(a3.source, '') <> 'sandbox'
                         order by a3.starts_at desc limit 5) y), '[]'::jsonb),
      'note', case when n.appointment_id is null then null else jsonb_build_object('note', n.note, 'diagnosis', n.diagnosis,
                  'updated_at', n.updated_at, 'revision', n.revision) end);

  elsif p_action = 'note_save' then
    note_txt := left(btrim(coalesce(p->>'note', '')), 2000);
    diag_txt := left(btrim(coalesce(p->>'diagnosis', '')), 500);
    if note_txt = '' and diag_txt = '' then raise exception 'اكتب الملاحظة أو التشخيص'; end if;
    insert into clinic_reception.doctor_visit_notes(appointment_id, workspace_id, patient_id, note, diagnosis, author_id)
      values (a.id, a.workspace_id, a.patient_id, note_txt, diag_txt, me)
    on conflict (appointment_id) do update set note = excluded.note, diagnosis = excluded.diagnosis, author_id = me,
      revision = clinic_reception.doctor_visit_notes.revision + 1, updated_at = now()
    returning * into n;
    insert into clinic_reception.doctor_visit_notes_log(appointment_id, actor_id, revision, note, diagnosis)
      values (a.id, me, n.revision, n.note, n.diagnosis);
    return jsonb_build_object('ok', true, 'revision', n.revision, 'updated_at', n.updated_at);

  elsif p_action in ('call', 'start', 'done') then
    begin tok := nullif(p->>'token', '')::uuid; exception when others then tok := null; end;
    return public.clinic_reception_journey_command(a.workspace_id,
      case p_action when 'call' then 'call' when 'start' then 'consultation_start' else 'visit_complete' end,
      case when p_action = 'done'
           then jsonb_build_object('appointment_id', a.id, 'reason', 'انتهى الكشف — من شاشة الطبيب')
                || case when coalesce(nullif(p->>'missing_ack', '')::boolean, false) then '{"missing_ack":true}'::jsonb else '{}'::jsonb end
           else jsonb_build_object('appointment_id', a.id) end,
      coalesce(tok, gen_random_uuid()));
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.doctor_day(text, jsonb) from public, anon;
grant execute on function public.doctor_day(text, jsonb) to authenticated;

-- ---------------------------------------------------------------- «نادِ» for the doctor's own patient
do $$
declare r record; d text; total int := 0;
  ca text := $a$when p_action in ('arrive','call','priority') then public.has_role('reception') or (public.has_role('nursing') or public.has_role('doctor_assistant')) or public.has_role('head_nursing')$a$;
  cb text := $b$when p_action in ('arrive','call','priority') then public.has_role('reception') or (public.has_role('nursing') or public.has_role('doctor_assistant')) or public.has_role('head_nursing')
      or (p_action = 'call' and public.has_role('sono_doctor') and clinic_reception.doctor_day_own(nullif(p_payload->>'appointment_id', '')::uuid))$b$;
begin
  for r in select p.oid from pg_proc p join pg_namespace s on s.oid = p.pronamespace
            where s.nspname in ('public', 'clinic_reception') and strpos(p.prosrc, ca) > 0 loop
    d := pg_get_functiondef(r.oid);
    total := total + (length(d) - length(replace(d, ca, ''))) / length(ca);
    insert into clinic_reception.doctor_day_saved_defs values (r.oid::regprocedure::text, d);
    execute replace(d, ca, cb);
  end loop;
  if total <> 1 then raise exception 'journey call rule anchor found % times (expected 1)', total; end if;
end $$;

-- ---------------------------------------------------------------- lab / radiology requests for today's own patient
create policy "doctor day insert" on public.patient_lab_requests for insert to authenticated
  with check (public.doctor_day_case_patient(patient_id));
create policy "doctor day read" on public.patient_lab_requests for select to authenticated
  using (public.doctor_day_case_patient(patient_id));
create policy "doctor day insert" on public.patient_radiology_requests for insert to authenticated
  with check (public.doctor_day_case_patient(patient_id));
create policy "doctor day read" on public.patient_radiology_requests for select to authenticated
  using (public.doctor_day_case_patient(patient_id));


-- system-supervisor write wall (#1605): the new tables get the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- >>> END migration body <<<
do $t$
declare doc_admin uuid; doc_uid uuid; nur_admin uuid; nur_uid uuid; rec_admin uuid; rec_uid uuid; err text; st text; v jsonb; n int;
begin
  select count(*) into n from pg_proc xr_p join pg_namespace xr_s on xr_s.oid = xr_p.pronamespace
   where xr_s.nspname in ('public','clinic_reception') and strpos(xr_p.prosrc, 'clinic_reception.doctor_day_own(nullif(p_payload') > 0;
  insert into dry values ('D2 call rule patched in one function', '1', n::text, n = 1);
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'sono_doctor', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into doc_admin, doc_uid
    from public.admins xr_a join clinic_people.people xr_pe on xr_pe.admin_id = xr_a.id and nullif(btrim(xr_pe.doctor_key), '') is not null
   where xr_a.active and xr_a.role = 'sono_doctor' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if doc_admin is null then raise exception 'no plain sono_doctor account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'nursing', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into nur_admin, nur_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'nursing' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if nur_admin is null then raise exception 'no plain nursing account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  -- ---- as the doctor
  perform set_config('request.jwt.claims', jsonb_build_object('sub', doc_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', doc_uid::text, true);
  begin
    execute 'set local role authenticated';
    v := public.doctor_day('list', '{}'::jsonb);
    execute 'reset role'; err := 'linked=' || coalesce(v->>'linked', 'null') || ' rows=' || jsonb_array_length(coalesce(v->'rows', '[]'::jsonb)); st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('D3 doctor: list answers', 'linked=true rows=N', st || err, st = '' and err like 'linked=true rows=%');
  begin
    execute 'set local role authenticated';
    perform public.doctor_day('patient', jsonb_build_object('appointment_id', gen_random_uuid()));
    execute 'reset role'; err := 'ACCEPTED'; st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('D4 doctor: patient of a random appointment refused', '42501 ليست من حالاتك', st || ' ' || err, st = '42501' and err like '%ليست من حالاتك%');
  begin
    execute 'set local role authenticated';
    perform public.clinic_reception_journey_command(gen_random_uuid(), 'call', jsonb_build_object('appointment_id', gen_random_uuid()), gen_random_uuid());
    execute 'reset role'; err := 'ACCEPTED'; st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('D5 doctor: call on a random appointment refused by the role rules', 'ليس لديك صلاحية', st || ' ' || err, err like '%ليس لديك صلاحية%');
  begin
    execute 'set local role authenticated';
    perform public.clinic_reception_journey_command(gen_random_uuid(), 'priority', jsonb_build_object('appointment_id', gen_random_uuid()), gen_random_uuid());
    execute 'reset role'; err := 'ACCEPTED'; st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('D6 doctor: priority still refused', 'ليس لديك صلاحية', st || ' ' || err, err like '%ليس لديك صلاحية%');
  begin
    execute 'set local role authenticated';
    insert into public.patient_lab_requests(patient_id, tests) values (gen_random_uuid(), '[]'::jsonb);
    execute 'reset role'; err := 'ACCEPTED'; st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('D10 doctor: lab request for a random patient refused', '42501 row-level security', st || ' ' || err, st = '42501');
  -- ---- as nursing
  perform set_config('request.jwt.claims', jsonb_build_object('sub', nur_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', nur_uid::text, true);
  begin
    execute 'set local role authenticated';
    perform public.clinic_reception_journey_command(gen_random_uuid(), 'call', jsonb_build_object('appointment_id', gen_random_uuid()), gen_random_uuid());
    execute 'reset role'; err := 'ACCEPTED'; st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('D7 nursing: call passes the role rules as before', 'an error that is not «ليس لديك صلاحية»', st || ' ' || err, err not like '%ليس لديك صلاحية%');
  begin
    execute 'set local role authenticated';
    perform public.doctor_day('patient', jsonb_build_object('appointment_id', gen_random_uuid()));
    execute 'reset role'; err := 'ACCEPTED'; st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('D9 nursing: doctor_day patient refused', '42501', st || ' ' || err, st = '42501');
  -- ---- as reception
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin
    execute 'set local role authenticated';
    perform public.clinic_reception_journey_command(gen_random_uuid(), 'call', jsonb_build_object('appointment_id', gen_random_uuid()), gen_random_uuid());
    execute 'reset role'; err := 'ACCEPTED'; st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('D8 reception: call passes the role rules as before', 'an error that is not «ليس لديك صلاحية»', st || ' ' || err, err not like '%ليس لديك صلاحية%');
  select count(*) into n from pg_policies where policyname in ('doctor day insert', 'doctor day read')
     and tablename in ('patient_lab_requests', 'patient_radiology_requests');
  insert into dry values ('D11 four doctor day policies', '4', n::text, n = 4);
  insert into dry values ('D12 grants', 'anon=false auth=true helper=false',
    'anon=' || has_function_privilege('anon', 'public.doctor_day(text,jsonb)', 'execute')
      || ' auth=' || has_function_privilege('authenticated', 'public.doctor_day(text,jsonb)', 'execute')
      || ' helper=' || has_function_privilege('authenticated', 'clinic_reception.doctor_day_own(uuid)', 'execute'),
    not has_function_privilege('anon', 'public.doctor_day(text,jsonb)', 'execute')
      and has_function_privilege('authenticated', 'public.doctor_day(text,jsonb)', 'execute')
      and not has_function_privilege('authenticated', 'clinic_reception.doctor_day_own(uuid)', 'execute'));
end $t$;
select step, expected, actual, case when ok then 'PASS' else 'FAIL' end result from dry order by ok, step;
rollback;
