-- Lead KPIs count «الليد جاب حجز / كشف» only when customer service really brought it (owner 2026-12-04, old leads, PR 2/2):
-- «لو المريض جاي من غير ما خدمة العملاء يتواصلوا معاه ما يتحسبش ان هو ليد جاب كشف، والعكس صحيح».
-- Before: report_staff_productivity / report_lead_response / report_metric_actual('leads_booked') counted the lead STATUS, and
-- ads_roi_by_campaign / business_owner_snapshot counted any booking date / number — so leads closed by reception or auto-linked
-- with no CS contact (e.g. the 205 old service_done rows) counted as lead bookings. The funnel, lead revenue / supplies and the
-- daily flash counted every linked booking, including auto-links with no CS contact.
-- Now all of them use public.lead_counts_booked / lead_counts_attended or clinic_reception.lead_sourced (20261205290000).
-- No lead, status, booking or invoice is changed — only how the reports count. Each function is patched in place by an exact
-- anchored text replacement of its LIVE definition (refused if the text is not there the expected number of times).
-- Not changed: the leads dashboard status chart (it shows lead statuses, not a KPI); report_ad_funnel / campaign_cost_per_booking
-- (by campaign, not by lead); report_patient_sources.
-- Rollback: supabase/rollbacks/20261205300000_lead_kpis_linked_only.rollback.sql (the reverse replacements, then drops the helpers).
begin;
do $$ begin
  if to_regprocedure('clinic_reception.lead_sourced(uuid)') is null or to_regprocedure('clinic_reception.lead_cs_contact_before(uuid,timestamptz)') is null then raise exception 'طبّق 20261205290000 (زيارات الاستقبال في ملف المريض) الأول'; end if;
  if to_regprocedure('public.report_metric_actual(text,date,uuid,uuid,text,text)') is null then raise exception 'الدالة public.report_metric_actual(text,date,uuid,uuid,text,text) مش موجودة'; end if;
  if to_regprocedure('public.report_staff_productivity(date,date,uuid)') is null then raise exception 'الدالة public.report_staff_productivity(date,date,uuid) مش موجودة'; end if;
  if to_regprocedure('public.report_lead_response(date,date,uuid)') is null then raise exception 'الدالة public.report_lead_response(date,date,uuid) مش موجودة'; end if;
  if to_regprocedure('public.ads_roi_by_campaign(date,date)') is null then raise exception 'الدالة public.ads_roi_by_campaign(date,date) مش موجودة'; end if;
  if to_regprocedure('public.business_owner_snapshot(text)') is null then raise exception 'الدالة public.business_owner_snapshot(text) مش موجودة'; end if;
  if to_regprocedure('public.lead_booking_funnel(date,date)') is null then raise exception 'الدالة public.lead_booking_funnel(date,date) مش موجودة'; end if;
  if to_regprocedure('public.lead_booking_funnel_by(date,date,text)') is null then raise exception 'الدالة public.lead_booking_funnel_by(date,date,text) مش موجودة'; end if;
  if to_regprocedure('clinic_reception.lead_revenue_rows(date,date)') is null then raise exception 'الدالة clinic_reception.lead_revenue_rows(date,date) مش موجودة'; end if;
  if to_regprocedure('clinic_reception.lead_supply_rows(date,date)') is null then raise exception 'الدالة clinic_reception.lead_supply_rows(date,date) مش موجودة'; end if;
  if to_regprocedure('public.lead_revenue_summary(date,date,text)') is null then raise exception 'الدالة public.lead_revenue_summary(date,date,text) مش موجودة'; end if;
  if to_regprocedure('public.report_daily_flash(date,uuid)') is null then raise exception 'الدالة public.report_daily_flash(date,uuid) مش موجودة'; end if;
  if to_regprocedure('public.lead_counts_booked(uuid)') is not null or to_regprocedure('clinic_reception.lead_legacy_on()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- A lead counts as «جاب حجز» / «جاب كشف» (owner 2026-12-04):
--   1) it has a live, not-cancelled booking linked to it that is lead-sourced (clinic_reception.lead_sourced) → yes;
--   2) it has linked bookings but none is lead-sourced (auto-linked with no CS contact before the booking) → no;
--   3) no linked booking at all (bookings made before the reception system, or by hand) — owner 2026-12-04 «طبّق أرقام الليدز (ج)»:
--      the old status rule (booked / booked_on_system / service_done, or booking date / number filled) counts ONLY if the lead
--      has a booking_date AND a real customer-service contact (clinic_reception.lead_cs_contact_before) on or before that date
--      (Cairo day). A CS contact after the booking is follow-up and does not count; no booking date = no credit.
--   «attended» is the same with arrived / completed (or service_done for case 3).
-- SECURITY DEFINER so security-invoker reports (ads_roi_by_campaign) can call them; they only return true/false for a lead id.
-- OWNER SWITCH (case 3 below, leads with NO linked booking — e.g. booked before the reception system):
--   true  = they count only with a real CS contact on or before their booking date (owner's choice (ج), 2026-12-04);
--   false = they never count, only linked lead-sourced bookings do.
-- Changing the owner's answer is ONE line: create or replace function clinic_reception.lead_legacy_on() … select false/true.
create function clinic_reception.lead_legacy_on() returns boolean language sql stable as $$ select true $$;
revoke all on function clinic_reception.lead_legacy_on() from public, anon, authenticated;

create function public.lead_counts_booked(p_lead uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  with lk as (
    select clinic_reception.lead_sourced(a.id) ok
      from clinic_reception.attributions t
      join clinic_reception.appointments a on a.id = t.appointment_id and a.status <> 'cancelled'
      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
     where t.lead_id = p_lead)
  select case when exists (select 1 from lk where ok) then true
              when exists (select 1 from lk) then false
              else clinic_reception.lead_legacy_on()
                   and exists (select 1 from public.leads l where l.id = p_lead
                             and (l.current_status in ('booked', 'booked_on_system', 'service_done')
                                  or l.booking_date is not null or l.booking_reference is not null)
                             and l.booking_date is not null
                             and clinic_reception.lead_cs_contact_before(p_lead, ((l.booking_date + 1)::timestamp at time zone 'Africa/Cairo'))) end
$$;
create function public.lead_counts_attended(p_lead uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  with lk as (
    select clinic_reception.lead_sourced(a.id) ok, a.status in ('arrived', 'completed') came
      from clinic_reception.attributions t
      join clinic_reception.appointments a on a.id = t.appointment_id and a.status <> 'cancelled'
      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
     where t.lead_id = p_lead)
  select case when exists (select 1 from lk where ok and came) then true
              when exists (select 1 from lk) then false
              else clinic_reception.lead_legacy_on()
                   and exists (select 1 from public.leads l where l.id = p_lead and l.current_status = 'service_done'
                             and l.booking_date is not null
                             and clinic_reception.lead_cs_contact_before(p_lead, ((l.booking_date + 1)::timestamp at time zone 'Africa/Cairo'))) end
$$;
revoke all on function public.lead_counts_booked(uuid) from public, anon;
revoke all on function public.lead_counts_attended(uuid) from public, anon;
grant execute on function public.lead_counts_booked(uuid) to authenticated;
grant execute on function public.lead_counts_attended(uuid) to authenticated;

create or replace function pg_temp.lk_patch(p_fn regprocedure, p_pairs text[], p_counts int[]) returns void language plpgsql as $p$
declare def text := pg_get_functiondef(p_fn); i int; n int;
begin
  for i in 1 .. array_length(p_pairs, 1) / 2 loop
    n := (length(def) - length(replace(def, p_pairs[2*i-1], ''))) / length(p_pairs[2*i-1]);
    if n <> p_counts[i] then raise exception 'مقطع % من % موجود % مرة (المتوقع %)؛ الدالة اتغيرت على السيرفر', i, p_fn, n, p_counts[i]; end if;
    def := replace(def, p_pairs[2*i-1], p_pairs[2*i]);
  end loop;
  execute def;
end $p$;

select pg_temp.lk_patch('public.report_metric_actual(text,date,uuid,uuid,text,text)', array[
  $q$and l.current_status in ('booked', 'booked_on_system', 'service_done')$q$,
  $q$and public.lead_counts_booked(l.id)$q$], array[1]);
select pg_temp.lk_patch('public.report_staff_productivity(date,date,uuid)', array[
  $q$count(*) filter (where current_status in ('booked', 'booked_on_system', 'service_done')) booked
           from public.leads$q$,
  $q$count(*) filter (where public.lead_counts_booked(id)) booked
           from public.leads$q$], array[1]);
select pg_temp.lk_patch('public.report_lead_response(date,date,uuid)', array[
  $q$x.current_status in ('booked', 'booked_on_system', 'service_done')$q$,
  $q$public.lead_counts_booked(x.id)$q$,
  $q$current_status in ('booked', 'booked_on_system', 'service_done')$q$,
  $q$public.lead_counts_booked(id)$q$], array[1,2]);
select pg_temp.lk_patch('public.ads_roi_by_campaign(date,date)', array[
  $q$(l.current_status in ('booked_on_system','service_done')
              or l.booking_date is not null or l.booking_reference is not null) as booked,
           (l.current_status = 'service_done') as attended,$q$,
  $q$public.lead_counts_booked(l.id) as booked,
           public.lead_counts_attended(l.id) as attended,$q$], array[1]);
select pg_temp.lk_patch('public.business_owner_snapshot(text)', array[
  $q$(select count(*) from public.leads where received_at>=from_ts and (booking_date is not null or booking_reference is not null))$q$,
  $q$(select count(*) from public.leads where received_at>=from_ts and public.lead_counts_booked(id))$q$], array[1]);
select pg_temp.lk_patch('public.lead_booking_funnel(date,date)', array[
  $q$where t.lead_id = l.id and a.status not in ('cancelled')$q$,
  $q$where t.lead_id = l.id and a.status not in ('cancelled') and clinic_reception.lead_sourced(a.id)$q$], array[1]);
select pg_temp.lk_patch('public.lead_booking_funnel_by(date,date,text)', array[
  $q$where t.lead_id = l.id and a.status not in ('cancelled')$q$,
  $q$where t.lead_id = l.id and a.status not in ('cancelled') and clinic_reception.lead_sourced(a.id)$q$], array[1]);
select pg_temp.lk_patch('clinic_reception.lead_revenue_rows(date,date)', array[
  $q$where t.lead_id is not null$q$,
  $q$where t.lead_id is not null and clinic_reception.lead_sourced(t.appointment_id)$q$], array[1]);
select pg_temp.lk_patch('clinic_reception.lead_supply_rows(date,date)', array[
  $q$where t.lead_id is not null$q$,
  $q$where t.lead_id is not null and clinic_reception.lead_sourced(t.appointment_id)$q$], array[1]);
select pg_temp.lk_patch('public.lead_revenue_summary(date,date,text)', array[
  $q$where t.lead_id is not null$q$,
  $q$where t.lead_id is not null and clinic_reception.lead_sourced(t.appointment_id)$q$], array[1]);
select pg_temp.lk_patch('public.report_daily_flash(date,uuid)', array[
  $q$where t.lead_id is not null and coalesce(a.source, '') <> 'sandbox'$q$,
  $q$where t.lead_id is not null and clinic_reception.lead_sourced(a.id) and coalesce(a.source, '') <> 'sandbox'$q$], array[1]);

notify pgrst, 'reload schema';
commit;
