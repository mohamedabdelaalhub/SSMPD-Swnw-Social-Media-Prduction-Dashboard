-- Rollback of 20261205300000_lead_kpis_linked_only.sql: the reverse anchored replacements, then the helpers are dropped.
begin;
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
  $q$and public.lead_counts_booked(l.id)$q$,
  $q$and l.current_status in ('booked', 'booked_on_system', 'service_done')$q$], array[1]);
select pg_temp.lk_patch('public.report_staff_productivity(date,date,uuid)', array[
  $q$count(*) filter (where public.lead_counts_booked(id)) booked
           from public.leads$q$,
  $q$count(*) filter (where current_status in ('booked', 'booked_on_system', 'service_done')) booked
           from public.leads$q$], array[1]);
select pg_temp.lk_patch('public.report_lead_response(date,date,uuid)', array[
  $q$public.lead_counts_booked(x.id)$q$,
  $q$x.current_status in ('booked', 'booked_on_system', 'service_done')$q$,
  $q$public.lead_counts_booked(id)$q$,
  $q$current_status in ('booked', 'booked_on_system', 'service_done')$q$], array[1,2]);
select pg_temp.lk_patch('public.ads_roi_by_campaign(date,date)', array[
  $q$public.lead_counts_booked(l.id) as booked,
           public.lead_counts_attended(l.id) as attended,$q$,
  $q$(l.current_status in ('booked_on_system','service_done')
              or l.booking_date is not null or l.booking_reference is not null) as booked,
           (l.current_status = 'service_done') as attended,$q$], array[1]);
select pg_temp.lk_patch('public.business_owner_snapshot(text)', array[
  $q$(select count(*) from public.leads where received_at>=from_ts and public.lead_counts_booked(id))$q$,
  $q$(select count(*) from public.leads where received_at>=from_ts and (booking_date is not null or booking_reference is not null))$q$], array[1]);
select pg_temp.lk_patch('public.lead_booking_funnel(date,date)', array[
  $q$where t.lead_id = l.id and a.status not in ('cancelled') and clinic_reception.lead_sourced(a.id)$q$,
  $q$where t.lead_id = l.id and a.status not in ('cancelled')$q$], array[1]);
select pg_temp.lk_patch('public.lead_booking_funnel_by(date,date,text)', array[
  $q$where t.lead_id = l.id and a.status not in ('cancelled') and clinic_reception.lead_sourced(a.id)$q$,
  $q$where t.lead_id = l.id and a.status not in ('cancelled')$q$], array[1]);
select pg_temp.lk_patch('clinic_reception.lead_revenue_rows(date,date)', array[
  $q$where t.lead_id is not null and clinic_reception.lead_sourced(t.appointment_id)$q$,
  $q$where t.lead_id is not null$q$], array[1]);
select pg_temp.lk_patch('clinic_reception.lead_supply_rows(date,date)', array[
  $q$where t.lead_id is not null and clinic_reception.lead_sourced(t.appointment_id)$q$,
  $q$where t.lead_id is not null$q$], array[1]);
select pg_temp.lk_patch('public.lead_revenue_summary(date,date,text)', array[
  $q$where t.lead_id is not null and clinic_reception.lead_sourced(t.appointment_id)$q$,
  $q$where t.lead_id is not null$q$], array[1]);
select pg_temp.lk_patch('public.report_daily_flash(date,uuid)', array[
  $q$where t.lead_id is not null and clinic_reception.lead_sourced(a.id) and coalesce(a.source, '') <> 'sandbox'$q$,
  $q$where t.lead_id is not null and coalesce(a.source, '') <> 'sandbox'$q$], array[1]);

drop function if exists public.lead_counts_booked(uuid);
drop function if exists public.lead_counts_attended(uuid);
drop function if exists clinic_reception.lead_legacy_on();
notify pgrst, 'reload schema';
commit;
