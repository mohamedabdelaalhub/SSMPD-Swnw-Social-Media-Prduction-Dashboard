-- «داشبورد الإدارة» in «إدارة الليدز والتواصل»: every figure follows the chosen period (owner 2026-12-04
-- «عايز الارقام والمؤشرات دي تتحدث حسب اختياري للفترة»). Before: «مفتوحة / مغلقة / تم الحجز» were always the live totals
-- («الوضع الحالي»), and the other blocks used plain UTC calendar days.
-- public.leads_dashboard_kpis(p_from date, p_to date) → one jsonb for the whole dashboard, on BUSINESS days (Cairo, the
-- clinic_reception.business_day_cutoff() hour, 04:00 by default — same as the other reports). Null from/to = open-ended.
--   open      = leads created during the period and are still open now (not service_done / rejected / no_response /
--               invalid_number);
--   closed    = leads that are closed now and whose closing (last move to a closed status in lead_status_log; the lead's
--               received time when there is no log) happened in the period;
--   booked    = leads that count as «جاب حجز» (public.lead_counts_booked — owner rule (ج), 20261205300000) whose booking day is
--               in the period (first lead-sourced live booking's creation, or the lead's booking_date when it has no linked booking);
--   by_status / by_acquisition_type = leads that came in during the period (same as before, now on business days);
--   manual invoices (lead_invoices) uploaded in the period: count always, amounts / income lists only for money roles
--   (super_admin, general_manager, financial_manager, accountant — same as leads-list?stats=1, «فصل الأرقام المالية»).
-- Readers: same as leads-list?stats=1 — the leads archive grant or a money role. Read-only, nothing written.
-- Rollback: supabase/rollbacks/20261205320000_leads_dashboard_period.rollback.sql
begin;
do $$ begin
  if to_regprocedure('public.lead_counts_booked(uuid)') is null or to_regprocedure('clinic_reception.lead_sourced(uuid)') is null then
    raise exception 'طبّق 20261205300000 (مؤشرات الليدز) الأول'; end if;
  if to_regprocedure('clinic_reception.business_day_cutoff()') is null or to_regprocedure('public.has_leads_archive_grant()') is null
     or to_regprocedure('public.has_role_for(uuid,text)') is null or to_regprocedure('public.my_admin_id()') is null then
    raise exception 'دوال يوم الشغل / الصلاحيات غير موجودة'; end if;
  if to_regprocedure('public.leads_dashboard_kpis(date,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.leads_dashboard_kpis(p_from date default null, p_to date default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare
  me uuid := public.my_admin_id();
  money boolean;
  cut interval := clinic_reception.business_day_cutoff() - time '00:00';
  t0 timestamptz;
  t1 timestamptz;
  closed_set text[] := array['service_done', 'rejected', 'no_response', 'invalid_number'];
  out jsonb;
begin
  if me is null then raise exception 'سجّل دخولك تاني' using errcode = '42501'; end if;
  money := public.has_role_for(me, 'super_admin') or public.has_role_for(me, 'general_manager')
        or public.has_role_for(me, 'financial_manager') or public.has_role_for(me, 'accountant');
  if not (money or public.has_leads_archive_grant()) then
    raise exception 'تقارير الليدز تحتاج صلاحية أرشيف الليدز أو دور إداري' using errcode = '42501';
  end if;
  if p_from is not null and p_to is not null and p_to < p_from then raise exception 'تاريخ البداية بعد النهاية' using errcode = '22023'; end if;
  t0 := case when p_from is null then '-infinity'::timestamptz else (p_from::timestamp + cut) at time zone 'Africa/Cairo' end;
  t1 := case when p_to is null then 'infinity'::timestamptz else ((p_to + 1)::timestamp + cut) at time zone 'Africa/Cairo' end;

  with came as (
    select l.id, l.current_status, l.acquisition_type from public.leads l
     where l.created_at >= t0 and l.created_at < t1),
  closed_now as (
    select l.id, coalesce((select max(s.changed_at) from public.lead_status_log s where s.lead_id = l.id and s.new_status = any(closed_set)),
                          l.created_at) closed_at
      from public.leads l where l.current_status = any(closed_set)),
  bk as (
    select l.id,
           coalesce((select min(a.created_at) from clinic_reception.attributions t
                       join clinic_reception.appointments a on a.id = t.appointment_id and a.status <> 'cancelled'
                       join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
                      where t.lead_id = l.id and clinic_reception.lead_sourced(a.id)),
                    case when l.booking_date is not null then (l.booking_date::timestamp + cut) at time zone 'Africa/Cairo' end) booked_at
      from public.leads l
     where public.lead_counts_booked(l.id)),
  inv as (
    select i.amount, nullif(trim(ld.requested_department), '') dept, ld.booked_by
      from public.lead_invoices i join public.leads ld on ld.id = i.lead_id
     where i.uploaded_at >= t0 and i.uploaded_at < t1)
  select jsonb_build_object(
    'from', p_from, 'to', p_to, 'business_day_cutoff', to_char(clinic_reception.business_day_cutoff(), 'HH24:MI'),
    'open', (select count(*) from came where not (current_status = any(closed_set))),
    'closed', (select count(*) from closed_now where closed_at >= t0 and closed_at < t1),
    'booked', (select count(*) from bk where booked_at >= t0 and booked_at < t1),
    'by_status', coalesce((select jsonb_object_agg(current_status, n) from (select current_status, count(*) n from came group by 1) s), '{}'::jsonb),
    'by_acquisition_type', jsonb_build_object(
       'organic', (select count(*) from came where acquisition_type = 'organic'),
       'ad', (select count(*) from came where acquisition_type = 'ad'),
       'unknown', (select count(*) from came where acquisition_type is distinct from 'organic' and acquisition_type is distinct from 'ad')),
    'invoices_count', (select count(*) from inv),
    'money_hidden', not money,
    'total_income', case when money then (select coalesce(sum(amount), 0) from inv) end,
    'income_by_employee', coalesce((select jsonb_agg(jsonb_build_object('employee_id', e.booked_by,
         'employee_name', case when e.booked_by is null then 'غير معروف' else coalesce(ad.name, '—') end,
         'invoices_count', e.n, 'total', case when money then e.total end) order by e.total desc nulls last, e.n desc)
       from (select booked_by, count(*) n, sum(amount) total from inv group by booked_by) e left join public.admins ad on ad.id = e.booked_by), '[]'::jsonb),
    'income_by_department', coalesce((select jsonb_agg(jsonb_build_object('department', coalesce(d.dept, 'غير محدد'),
         'invoices_count', d.n, 'total', case when money then d.total end) order by d.total desc nulls last, d.n desc)
       from (select dept, count(*) n, sum(amount) total from inv group by dept) d), '[]'::jsonb))
  into out;
  return out;
end $$;
revoke all on function public.leads_dashboard_kpis(date, date) from public, anon;
grant execute on function public.leads_dashboard_kpis(date, date) to authenticated;

notify pgrst, 'reload schema';
commit;
