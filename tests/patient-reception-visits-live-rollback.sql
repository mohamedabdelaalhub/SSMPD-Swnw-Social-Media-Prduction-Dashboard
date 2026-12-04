-- Live dry-run of 20261205290000_patient_reception_visits.sql in ONE transaction that ends in ROLLBACK (nothing persists).
-- The migration body is copied verbatim (tests/patient-reception-visits-sql.cjs checks it). Then on the live server:
--   0) how the existing lead links split: manual (CS «احجز للمريض» / «ربط بليد») vs auto-linked, and how many auto links count
--      as «من الليدز» (CS contact before the booking) vs «من غير تواصل خدمة العملاء» — printed, nothing changed;
--   1) a super_admin (archive access) reads the patient file list of a patient that has a lead-linked booking: an array, every
--      row has lead_sourced, agent only on lead rows, no cancelled rows, no trial workspace;
--   2) reception Mazen (admin f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb) — allowed only if his archive/leads access says so (printed);
--   3) a designer (no archive / leads access) is refused with 42501.
-- Run: psql -v ON_ERROR_STOP=1 -f tests/patient-reception-visits-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.attributions') is null or to_regclass('public.lead_attempts') is null then raise exception 'جداول الحجز/الليدز غير موجودة'; end if;
  if to_regprocedure('clinic_reception.lead_booking_agent(uuid)') is null then raise exception 'طبّق 20261201110000 الأول'; end if;
  if to_regprocedure('public.is_assigned_doctor_for_patient(uuid)') is null or to_regprocedure('public.can_access_leads()') is null
     or to_regprocedure('public.has_archive_access()') is null or to_regprocedure('public.has_archive_review_access()') is null then
    raise exception 'دوال صلاحيات الأرشيف غير موجودة'; end if;
  if to_regprocedure('public.patient_reception_visits(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_reception.lead_cs_contact_before(p_lead uuid, p_at timestamptz) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (
    select 1 from public.lead_attempts t
     where t.lead_id = p_lead and t.attempt_date < p_at and t.employee_id is not null
       and (exists (select 1 from public.admins ad where ad.id = t.employee_id and ad.role = 'customer_service')
            or exists (select 1 from public.admin_extra_roles e where e.admin_id = t.employee_id and e.role = 'customer_service'))
       and coalesce(t.notes, '') not like 'حجز: %'
       and coalesce(t.notes, '') not like 'حجز تلقائي من الاستقبال%'
       and coalesce(t.notes, '') not like 'الاستقبال اتصل%'
       and coalesce(t.notes, '') not like 'تمت الخدمة في الاستقبال%'
       and coalesce(t.notes, '') not like '[ملخص آلي%')
$$;
revoke all on function clinic_reception.lead_cs_contact_before(uuid, timestamptz) from public, anon, authenticated;

create function clinic_reception.lead_sourced(p_appointment uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((
    select case when coalesce(t.snapshot->>'auto', '') = 'true'
                then clinic_reception.lead_cs_contact_before(t.lead_id, a.created_at)
                else true end
      from clinic_reception.attributions t
      join clinic_reception.appointments a on a.id = t.appointment_id
     where t.appointment_id = p_appointment and t.lead_id is not null), false)
$$;
revoke all on function clinic_reception.lead_sourced(uuid) from public, anon, authenticated;

create function public.patient_reception_visits(p_patient uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare out jsonb;
begin
  if p_patient is null then return '[]'::jsonb; end if;
  if not (public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
          or public.is_assigned_doctor_for_patient(p_patient)) then
    raise exception 'غير مسموح' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(r order by (r->>'starts_at') desc), '[]'::jsonb) into out from (
    select jsonb_build_object(
      'appointment_id', a.id,
      'starts_at', a.starts_at,
      'status', a.status,
      'doctor', pr.name,
      'service', s.name,
      'visit_no', v.visit_no,
      'booking_source', a.source,
      'lead_sourced', ls.ok,
      'agent', case when ls.ok then coalesce((select ad.name from public.admins ad where ad.id = clinic_reception.lead_booking_agent(a.id)), 'خدمة العملاء') end
    ) r
      from clinic_reception.patients cp
      join clinic_reception.workspaces w on w.id = cp.workspace_id and w.mode = 'live'
      join clinic_reception.appointments a on a.patient_id = cp.id and a.status <> 'cancelled'
      join clinic_reception.providers pr on pr.id = a.provider_id
      join clinic_reception.services s on s.id = a.service_id
      left join clinic_reception.visits v on v.appointment_id = a.id
      cross join lateral (select clinic_reception.lead_sourced(a.id) ok) ls
     where cp.patient_id = p_patient
     limit 500) q;
  return out;
end $$;
revoke all on function public.patient_reception_visits(uuid) from public, anon;
grant execute on function public.patient_reception_visits(uuid) to authenticated;

notify pgrst, 'reload schema';

create temp table prv_result(step text, ok boolean, detail text) on commit drop;
grant all on prv_result to authenticated;
insert into prv_result
select '0 link split (info)', true,
       format('linked=%s manual=%s auto=%s auto_counts_as_lead=%s auto_no_cs=%s',
              count(*), count(*) filter (where coalesce(t.snapshot->>'auto','') <> 'true'),
              count(*) filter (where coalesce(t.snapshot->>'auto','') = 'true'),
              count(*) filter (where coalesce(t.snapshot->>'auto','') = 'true' and clinic_reception.lead_sourced(t.appointment_id)),
              count(*) filter (where coalesce(t.snapshot->>'auto','') = 'true' and not clinic_reception.lead_sourced(t.appointment_id)))
  from clinic_reception.attributions t join clinic_reception.workspaces w on w.id = t.workspace_id and w.mode = 'live'
 where t.lead_id is not null;
do $$ declare sa uuid; rc uuid; dz uuid; pid uuid; r jsonb; n int;
begin
  select coalesce(user_id, id) into sa from public.admins where active and role = 'super_admin' order by id limit 1;
  select coalesce(user_id, id) into rc from public.admins where id = 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb' or user_id = 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb' limit 1;
  select coalesce(user_id, id) into dz from public.admins a where active and role = 'designer'
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id) and not coalesce(a.has_archive_access, false) order by id limit 1;
  select cp.patient_id into pid from clinic_reception.attributions t
    join clinic_reception.appointments a on a.id = t.appointment_id
    join clinic_reception.patients cp on cp.id = a.patient_id and cp.patient_id is not null
    join clinic_reception.workspaces w on w.id = t.workspace_id and w.mode = 'live'
   where t.lead_id is not null order by a.starts_at desc limit 1;
  if sa is null or rc is null or pid is null then raise exception 'super_admin / reception / linked patient missing'; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa::text, true);
  execute 'set local role authenticated';
  r := public.patient_reception_visits(pid);
  execute 'reset role';
  select count(*) into n from jsonb_array_elements(r) e where not (e ? 'lead_sourced') or e->>'status' = 'cancelled'
     or ((e->>'lead_sourced')::boolean = false and e->>'agent' is not null);
  insert into prv_result values ('1 super_admin reads the patient list', jsonb_typeof(r) = 'array' and jsonb_array_length(r) > 0 and n = 0,
     format('rows=%s lead=%s', jsonb_array_length(r), (select count(*) from jsonb_array_elements(r) e where (e->>'lead_sourced')::boolean)));

  perform set_config('request.jwt.claims', jsonb_build_object('sub', rc, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rc::text, true);
  begin
    execute 'set local role authenticated';
    r := public.patient_reception_visits(pid);
    execute 'reset role';
    insert into prv_result values ('2 reception (info)', true, 'allowed: rows=' || jsonb_array_length(r));
  exception when insufficient_privilege then execute 'reset role'; insert into prv_result values ('2 reception (info)', true, 'refused (no archive/leads access): ' || sqlerrm);
  end;

  if dz is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', dz, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', dz::text, true);
    begin
      execute 'set local role authenticated';
      r := public.patient_reception_visits(pid);
      execute 'reset role';
      insert into prv_result values ('3 designer refused', false, 'NOT refused');
    exception when insufficient_privilege then execute 'reset role'; insert into prv_result values ('3 designer refused', true, sqlerrm);
    end;
  else insert into prv_result values ('3 designer refused', true, 'no plain designer — skipped'); end if;
end $$;
select step, ok, detail from prv_result order by step;
do $$ begin if exists (select 1 from prv_result where not ok) then raise exception 'patient_reception_visits live check failed'; end if; end $$;
rollback;
