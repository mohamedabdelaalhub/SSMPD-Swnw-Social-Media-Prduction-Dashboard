-- Patient file «الزيارات والمتابعات»: reception visits with their source (owner 2026-12-04, old leads):
-- «الليد اللي يتعمل منه حجز يظهر في الريسبشن ويتربط بالملف بتاعه، لكن مش كل حجز يتربط بليد … الكشوفات القديمة تظهر في تاريخ الملف،
--  ولكن ما تظهرش ان هي جاية من الليدز … بدون تواصل من خدمة العملاء».
--   * clinic_reception.lead_cs_contact_before(lead, at): the lead had a REAL customer-service contact attempt before `at`
--     (a lead_attempts row by a customer_service employee — role or extra role — that is not one of the lines the system writes
--     itself: «حجز: …», «حجز تلقائي من الاستقبال…», «الاستقبال اتصل…», «تمت الخدمة في الاستقبال…», messenger summaries).
--   * clinic_reception.lead_sourced(appointment): the booking counts as «من الليدز» only when it is linked to a lead
--     (attributions.lead_id) AND either the link was made on purpose (customer service «احجز للمريض» / reception «ربط بليد»), or it
--     was made by the removed auto-link trigger (snapshot auto = true) and the lead had a CS contact before the booking was created
--     (main chat 7 / owner rule 2026-12-04). Everything else = «من غير تواصل خدمة العملاء». Shared with the lead KPIs PR.
--   * public.patient_reception_visits(p_patient): read-only list of the patient's LIVE-workspace reception bookings (not cancelled):
--     date, status, doctor, service, visit number, booking source, and lead_sourced + the CS agent's name. Same readers as the
--     patient file's visit history (patient_visits "visits read"): archive / archive review / leads access / assigned doctor.
-- No money, nothing written, no lead is changed (the 205 old service_done leads stay as they are).
-- Rollback: supabase/rollbacks/20261205290000_patient_reception_visits.rollback.sql
begin;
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
commit;
