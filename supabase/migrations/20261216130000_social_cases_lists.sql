-- «تقرير حالات السوشيال ميديا» — two detailed lists under the same report (owner 2026-12-16 «عايز تقرير اوضح … الحالات والتواريخ ومع مين والخدمات والتكلفة /
-- تقرير تاني واضح فيه الحجوزات بس»; mockup PR #1502 approved «موافق على تقرير السوشيال»):
--   1) «تفاصيل الحالات»: one row per service line (order) of the social-sourced bookings of the period — booking date, patient file / name, doctor,
--      service, quantity, price, discount, total, contract share (invoices.payer_amount), source, kind (lead / direct). Cancelled orders are left out.
--   2) «الحجوزات»: one row per social-sourced booking, attended or not (booked / arrived / completed / cancelled / no_show) — booking date, visit date + time,
--      patient file / name, specialty (service department), doctor, service, status, «اتغيّر ميعاده» + how many times (reschedule rows in clinic_reception.audit — checked live 2026-12-16: every row matches an appointment, audit 'book' 925 vs 928 appointments),
--      source, who booked (appointments.created_by).
-- READ-ONLY. ONE function: public.report_social_cases_detail(p_from, p_to, p_branch) → jsonb {cases, cases_total, bookings, bookings_total, money, names, cap}.
-- The cohort is EXACTLY the one of report_social_cases (20261215800000): live workspaces of the branch filter, booked (appointments.created_at, Cairo day) in the
-- period, lead-driven (clinic_reception.lead_sourced) or direct with a social source and no lead; unknown-source and non-social bookings are not in it.
-- That function is NOT touched (rule 11). The cohort is copied into the private clinic_reception.social_case_cohort (not granted) and used only here.
-- Access: same report code 'social_cases' (management + financial manager + super admin). Money columns (price, discount, total, share) are NULL unless
-- public.money_scope() = 'all'. Patient name / file only with the data permission (can_access_leads or has_archive_access) — the same gate as the summary.
-- No phone is returned (no report of the reports center shows one). Capped at 1500 rows per list (newest first); the answer carries the real totals.
-- Nothing removed. Rollback: supabase/rollbacks/20261216130000_social_cases_lists.rollback.sql
-- Live dry-run (rolled back): tests/social-cases-lists-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.report_social_cases(date,date,uuid)') is null then raise exception 'طبّق 20261215800000 (تقرير حالات السوشيال) الأول'; end if;
  if to_regprocedure('public.report_require(text)') is null or to_regprocedure('public.report_check_period(date,date)') is null
     or to_regprocedure('public.report_workspaces(uuid)') is null or to_regprocedure('public.money_scope()') is null
     or to_regprocedure('clinic_reception.lead_sourced(uuid)') is null then raise exception 'مكونات التقارير أو الليدز مش موجودة'; end if;
  if to_regprocedure('public.report_social_cases_detail(date,date,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the cohort of report_social_cases, one row per booking (cancelled ones included; the callers filter) — internal, not granted
create function clinic_reception.social_case_cohort(p_from date, p_to date, p_branch uuid)
returns table(appointment_id uuid, kind text, src text, campaign text)
language sql stable security definer set search_path = pg_catalog, public as $$
  with ap as (
    select a.id, a.source asrc, a.created_at, t.lead_id, t.source tsrc,
           coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')) campaign,
           coalesce((select clinic_reception.lead_sourced(a.id)), false) lead_driven
      from clinic_reception.appointments a
      join public.report_workspaces(p_branch) w on w.workspace_id = a.workspace_id
      left join clinic_reception.attributions t on t.appointment_id = a.id
     where (a.created_at at time zone 'Africa/Cairo')::date between p_from and p_to and coalesce(a.source, '') <> 'sandbox')
  select ap.id,
         case when ap.lead_driven then 'lead'
              when ap.lead_id is null and ap.asrc in ('whatsapp', 'messenger', 'instagram', 'facebook', 'facebook_form', 'ad') then 'direct' end,
         case when ap.lead_driven then coalesce(ap.tsrc, ap.asrc) else ap.asrc end,
         ap.campaign
    from ap
   where ap.lead_driven or (ap.lead_id is null and ap.asrc in ('whatsapp', 'messenger', 'instagram', 'facebook', 'facebook_form', 'ad'))
$$;
revoke all on function clinic_reception.social_case_cohort(date, date, uuid) from public, anon, authenticated;

create function public.report_social_cases_detail(p_from date, p_to date, p_branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare
  v jsonb; mny boolean; nm boolean; cap constant int := 1500;
begin
  perform public.report_require('social_cases');
  perform public.report_check_period(p_from, p_to);
  mny := public.money_scope() = 'all';
  nm := coalesce(public.can_access_leads(), false) or coalesce(public.has_archive_access(), false);

  with co as (select * from clinic_reception.social_case_cohort(p_from, p_to, p_branch)),
  lines as (
    select a.created_at booked_at, a.id appointment_id, o.created_at order_at, pt.file_no, pt.name pname, pr.name doctor, s.name service,
           o.quantity, o.price, round(o.price * o.quantity * o.discount / 100, 2) discount_amt, round(o.price * o.quantity * (1 - o.discount / 100), 2) total,
           coalesce(i.payer_amount, 0) share, co.src, co.kind
      from co
      join clinic_reception.appointments a on a.id = co.appointment_id and a.status <> 'cancelled'
      join clinic_reception.visits vs on vs.appointment_id = a.id
      join clinic_reception.orders o on o.visit_id = vs.id and o.status <> 'cancelled'
      join clinic_reception.services s on s.id = o.service_id
      join clinic_reception.providers pr on pr.id = o.provider_id
      join clinic_reception.patients pt on pt.id = a.patient_id
      left join clinic_reception.invoices i on i.order_id = o.id),
  lim as (select *, count(*) over () n from lines order by booked_at desc, appointment_id, order_at limit cap),
  bk as (
    select a.created_at booked_at, a.starts_at, a.id, a.status, pt.file_no, pt.name pname, s.department, pr.name doctor, s.name service, co.src, co.kind,
           (select count(*) from clinic_reception.audit au where au.action = 'reschedule' and au.entity_id = a.id)::int reschedules,
           ad.name booked_by
      from co
      join clinic_reception.appointments a on a.id = co.appointment_id
      join clinic_reception.services s on s.id = a.service_id
      join clinic_reception.providers pr on pr.id = a.provider_id
      join clinic_reception.patients pt on pt.id = a.patient_id
      left join public.admins ad on ad.id = a.created_by),
  blim as (select *, count(*) over () n from bk order by starts_at desc, id limit cap)
  select jsonb_build_object(
    'from', p_from, 'to', p_to, 'money', mny, 'names', nm, 'cap', cap,
    'cases', coalesce((select jsonb_agg(jsonb_build_object('appointment_id', appointment_id, 'booked_at', booked_at,
        'file', case when nm then file_no end, 'name', case when nm then pname end, 'doctor', doctor, 'service', service, 'quantity', quantity,
        'price', case when mny then price end, 'discount', case when mny then discount_amt end, 'total', case when mny then total end,
        'share', case when mny then share end, 'source', src, 'kind', kind) order by booked_at desc, appointment_id, order_at) from lim), '[]'::jsonb),
    'cases_total', coalesce((select max(n) from lim), 0),
    'bookings', coalesce((select jsonb_agg(jsonb_build_object('appointment_id', id, 'booked_at', booked_at, 'starts_at', starts_at,
        'file', case when nm then file_no end, 'name', case when nm then pname end, 'specialty', department, 'doctor', doctor, 'service', service,
        'status', status, 'rescheduled', reschedules > 0, 'reschedule_count', reschedules, 'source', src, 'kind', kind, 'booked_by', booked_by) order by starts_at desc, id) from blim), '[]'::jsonb),
    'bookings_total', coalesce((select max(n) from blim), 0))
    into v;
  return v;
end $$;
revoke all on function public.report_social_cases_detail(date, date, uuid) from public, anon;
grant execute on function public.report_social_cases_detail(date, date, uuid) to authenticated;
comment on function public.report_social_cases_detail(date, date, uuid) is 'تقرير حالات السوشيال ميديا — القايمتين التفصيليتين (2026-12-16): للقراءة بس، الفلوس بـmoney_scope=all، الأسماء بصلاحية البيانات';

commit;
