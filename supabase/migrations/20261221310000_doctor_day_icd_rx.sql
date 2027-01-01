-- «عيادتي اليوم» — ICD-11 on the doctor's diagnosis + «الروشتة» from the sheet (owner 2026-12-21, relayed by the main chat:
-- «التشخيص» uses the existing ICD-11 picker, saved with code + version; a «الروشتة» button opens the existing prescription form).
-- 1. clinic_reception.doctor_visit_notes (+_log): two nullable columns diagnosis_icd_code / diagnosis_icd_release — same names,
--    same format check as the archive forms (20261204120000). A code is never stored without its WHO release.
--    (if not exists: the rollback keeps the columns, so a re-apply after a rollback works.)
-- 2. public.doctor_day: CREATE OR REPLACE from the 20261221300000 body with three additive changes only —
--    note_save stores the code (only beside a diagnosis text; bad format → 'رمز ICD-11 غير صالح'), patient returns it on «note»
--    and on «آخر الزيارات». Every other action is byte-for-byte the same. The live body is saved first
--    (clinic_reception.doctor_day_saved_defs, sig 'icd-prior:public.doctor_day(text,jsonb)') and the rollback restores it.
-- 3. public.patient_prescriptions: additive PERMISSIVE insert / read policies for the case doctor of a booking of TODAY
--    (public.doctor_day_case_patient) — the same rule as the lab / radiology requests in 20261221300000. No update, no delete.
-- Nothing removed. Rollback: supabase/rollbacks/20261221310000_doctor_day_icd_rx.rollback.sql
-- Live dry-run (rolled back): tests/doctor-day-icd-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.doctor_visit_notes') is null or to_regprocedure('public.doctor_day(text,jsonb)') is null then
    raise exception 'طبّق «عيادتي اليوم» (20261221300000) الأول'; end if;
  if to_regprocedure('public.doctor_day_case_patient(uuid)') is null then raise exception 'doctor_day_case_patient مش موجودة'; end if;
  if to_regclass('public.patient_prescriptions') is null then raise exception 'جدول الروشتة مش موجود'; end if;
  if exists (select 1 from clinic_reception.doctor_day_saved_defs where sig = 'icd-prior:public.doctor_day(text,jsonb)') then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into clinic_reception.doctor_day_saved_defs(sig, def)
  values ('icd-prior:public.doctor_day(text,jsonb)', pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure));

-- ---------------------------------------------------------------- ICD-11 columns on the doctor's note
do $$
declare t text;
begin
  foreach t in array array['doctor_visit_notes', 'doctor_visit_notes_log'] loop
    execute format('alter table clinic_reception.%I add column if not exists diagnosis_icd_code text', t);
    execute format('alter table clinic_reception.%I add column if not exists diagnosis_icd_release text', t);
  end loop;
end $$;
alter table clinic_reception.doctor_visit_notes drop constraint if exists doctor_visit_notes_icd_code_format;
alter table clinic_reception.doctor_visit_notes add constraint doctor_visit_notes_icd_code_format check (
  diagnosis_icd_code is null
  or (diagnosis_icd_code ~ '^[0-9A-Z]{4}(\.[0-9A-Z]{1,2})?$' and diagnosis_icd_release is not null
      and diagnosis_icd_release ~ '^[0-9]{4}-[0-9]{2}$'));
comment on column clinic_reception.doctor_visit_notes.diagnosis_icd_code is
  'WHO ICD-11 MMS code picked for the diagnosis (null = free text only). The text stays in diagnosis.';
comment on column clinic_reception.doctor_visit_notes.diagnosis_icd_release is 'ICD-11 MMS release of diagnosis_icd_code, e.g. 2026-01.';

-- ---------------------------------------------------------------- the RPC (additive changes, see header)
create or replace function public.doctor_day(p_action text, p_payload jsonb default '{}') returns jsonb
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
  note_txt text; diag_txt text; icd_code text; icd_rel text;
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
                  'service', y.service, 'doctor', y.doctor, 'diagnosis', y.diagnosis, 'diagnosis_icd_code', y.icd) order by y.starts_at desc)
                  from (select a3.starts_at, s3.name service, pr3.name doctor, nullif(dn.diagnosis, '') diagnosis, dn.diagnosis_icd_code icd
                          from clinic_reception.appointments a3
                          join clinic_reception.providers pr3 on pr3.id = a3.provider_id
                          left join clinic_reception.services s3 on s3.id = a3.service_id
                          left join clinic_reception.doctor_visit_notes dn on dn.appointment_id = a3.id
                         where a3.patient_id = rp.id and a3.id <> a.id and a3.starts_at < a.starts_at
                           and a3.status not in ('cancelled','no_show') and coalesce(a3.source, '') <> 'sandbox'
                         order by a3.starts_at desc limit 5) y), '[]'::jsonb),
      'note', case when n.appointment_id is null then null else jsonb_build_object('note', n.note, 'diagnosis', n.diagnosis,
                  'diagnosis_icd_code', n.diagnosis_icd_code, 'diagnosis_icd_release', n.diagnosis_icd_release,
                  'updated_at', n.updated_at, 'revision', n.revision) end);

  elsif p_action = 'note_save' then
    note_txt := left(btrim(coalesce(p->>'note', '')), 2000);
    diag_txt := left(btrim(coalesce(p->>'diagnosis', '')), 500);
    if note_txt = '' and diag_txt = '' then raise exception 'اكتب الملاحظة أو التشخيص'; end if;
    -- ICD-11: a code only beside a diagnosis text, with its WHO release (same format as the archive forms, 20261204120000)
    icd_code := case when diag_txt = '' then null else nullif(upper(btrim(coalesce(p->>'diagnosis_icd_code', ''))), '') end;
    icd_rel := case when icd_code is null then null else nullif(btrim(coalesce(p->>'diagnosis_icd_release', '')), '') end;
    if icd_code is not null and (icd_code !~ '^[0-9A-Z]{4}(\.[0-9A-Z]{1,2})?$' or icd_rel is null or icd_rel !~ '^[0-9]{4}-[0-9]{2}$') then
      raise exception 'رمز ICD-11 غير صالح'; end if;
    insert into clinic_reception.doctor_visit_notes(appointment_id, workspace_id, patient_id, note, diagnosis, diagnosis_icd_code, diagnosis_icd_release, author_id)
      values (a.id, a.workspace_id, a.patient_id, note_txt, diag_txt, icd_code, icd_rel, me)
    on conflict (appointment_id) do update set note = excluded.note, diagnosis = excluded.diagnosis,
      diagnosis_icd_code = excluded.diagnosis_icd_code, diagnosis_icd_release = excluded.diagnosis_icd_release, author_id = me,
      revision = clinic_reception.doctor_visit_notes.revision + 1, updated_at = now()
    returning * into n;
    insert into clinic_reception.doctor_visit_notes_log(appointment_id, actor_id, revision, note, diagnosis, diagnosis_icd_code, diagnosis_icd_release)
      values (a.id, me, n.revision, n.note, n.diagnosis, n.diagnosis_icd_code, n.diagnosis_icd_release);
    return jsonb_build_object('ok', true, 'revision', n.revision, 'updated_at', n.updated_at,
      'diagnosis_icd_code', n.diagnosis_icd_code, 'diagnosis_icd_release', n.diagnosis_icd_release);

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

-- ---------------------------------------------------------------- «الروشتة» for today's own patient
create policy "doctor day insert" on public.patient_prescriptions for insert to authenticated
  with check (public.doctor_day_case_patient(patient_id));
create policy "doctor day read" on public.patient_prescriptions for select to authenticated
  using (public.doctor_day_case_patient(patient_id));

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
commit;
