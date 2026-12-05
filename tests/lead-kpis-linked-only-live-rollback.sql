-- Live dry-run of 20261205300000_lead_kpis_linked_only.sql in ONE transaction that ends in ROLLBACK (nothing persists).
-- Needs 20261205290000 (PR #1132) applied first. Prints every touched KPI BEFORE and AFTER as super_admin on the live server
-- (90 days / this month / 30 days of daily flash / all-time lead revenue rows), then the old-leads picture (statuses vs what now
-- counts), then runs the rollback body and checks every patched definition is back byte-for-byte.
-- The migration body is copied verbatim (tests/lead-kpis-linked-only-sql.cjs checks it).
-- Run: psql -v ON_ERROR_STOP=1 -f tests/lead-kpis-linked-only-live-rollback.sql
begin;
set local lock_timeout = '5s';
create temp table lk_num(kpi text, stage text, value text) on commit drop;
grant all on lk_num to authenticated;
create temp table lk_def(fn text, def text) on commit drop;
insert into lk_def select f, pg_get_functiondef(f::regprocedure) from unnest(array[
  'public.report_metric_actual(text,date,uuid,uuid,text,text)', 'public.report_staff_productivity(date,date,uuid)',
  'public.report_lead_response(date,date,uuid)', 'public.ads_roi_by_campaign(date,date)', 'public.business_owner_snapshot(text)',
  'public.lead_booking_funnel(date,date)', 'public.lead_booking_funnel_by(date,date,text)', 'clinic_reception.lead_revenue_rows(date,date)',
  'clinic_reception.lead_supply_rows(date,date)', 'public.lead_revenue_summary(date,date,text)', 'public.report_daily_flash(date,uuid)']) f;
select set_config('lk.stage', '1 before', true);
do $$ declare sa uuid; d1 date := current_date - 90; d2 date := current_date; m date := date_trunc('month', current_date)::date; r jsonb; v text; stage text := current_setting('lk.stage');
begin
  select coalesce(user_id, id) into sa from public.admins where active and role = 'super_admin' order by id limit 1;
  if sa is null then raise exception 'super_admin missing'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa::text, true);
  execute 'set local role authenticated';
  begin r := public.report_staff_productivity(d1, d2, null); v := r->'totals'->>'leads_booked'; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('staff_productivity leads_booked (90d)', stage, v);
  begin r := public.report_lead_response(d1, d2, null); v := r->'totals'->>'booked'; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('lead_response booked (90d)', stage, v);
  begin select sum(booked_leads)::text || ' / attended ' || sum(attended_leads)::text into v from public.ads_roi_by_campaign(d1, d2); exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('ads_roi booked / attended (90d)', stage, v);
  begin r := public.business_owner_snapshot('month'); v := coalesce(r->'leads'->>'booked', r::text); exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('business_owner_snapshot leads.booked (month)', stage, left(v, 200));
  begin select sum((e->>'booked')::int)::text || ' / attended ' || sum((e->>'attended')::int)::text into v from jsonb_array_elements(public.lead_booking_funnel(d1, d2)) e; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('lead_booking_funnel booked / attended (90d)', stage, v);
  begin select sum((e->>'booked')::int)::text into v from jsonb_array_elements(public.lead_booking_funnel_by(d1, d2, 'source')) e; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('lead_booking_funnel_by booked (90d)', stage, v);
  begin r := public.lead_revenue_summary(d1, d2, 'agent'); v := left(coalesce(r->>'totals', r::text), 300); exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('lead_revenue_summary totals (90d)', stage, v);
  begin select sum(coalesce((public.report_daily_flash(d, null)->>'leads_booked')::int, 0))::text into v from generate_series((current_date - 29)::timestamp, current_date::timestamp, interval '1 day') g(ts), lateral (select g.ts::date d) dd; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('daily_flash leads_booked (sum 30d)', stage, v);
  execute 'reset role';
  begin v := public.report_metric_actual('leads_booked', m, null, null, null, null)::text; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('metric_actual leads_booked (this month)', stage, v);
  select coalesce(sum(collected), 0)::text into v from clinic_reception.lead_revenue_rows(null, null);
  insert into lk_num values ('lead_revenue_rows collected (all time)', stage, v);
end $$;

-- ===== migration body (verbatim) =====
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
-- ===== end of migration body =====
select set_config('lk.stage', '2 after', true);
do $$ declare sa uuid; d1 date := current_date - 90; d2 date := current_date; m date := date_trunc('month', current_date)::date; r jsonb; v text; stage text := current_setting('lk.stage');
begin
  select coalesce(user_id, id) into sa from public.admins where active and role = 'super_admin' order by id limit 1;
  if sa is null then raise exception 'super_admin missing'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa::text, true);
  execute 'set local role authenticated';
  begin r := public.report_staff_productivity(d1, d2, null); v := r->'totals'->>'leads_booked'; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('staff_productivity leads_booked (90d)', stage, v);
  begin r := public.report_lead_response(d1, d2, null); v := r->'totals'->>'booked'; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('lead_response booked (90d)', stage, v);
  begin select sum(booked_leads)::text || ' / attended ' || sum(attended_leads)::text into v from public.ads_roi_by_campaign(d1, d2); exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('ads_roi booked / attended (90d)', stage, v);
  begin r := public.business_owner_snapshot('month'); v := coalesce(r->'leads'->>'booked', r::text); exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('business_owner_snapshot leads.booked (month)', stage, left(v, 200));
  begin select sum((e->>'booked')::int)::text || ' / attended ' || sum((e->>'attended')::int)::text into v from jsonb_array_elements(public.lead_booking_funnel(d1, d2)) e; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('lead_booking_funnel booked / attended (90d)', stage, v);
  begin select sum((e->>'booked')::int)::text into v from jsonb_array_elements(public.lead_booking_funnel_by(d1, d2, 'source')) e; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('lead_booking_funnel_by booked (90d)', stage, v);
  begin r := public.lead_revenue_summary(d1, d2, 'agent'); v := left(coalesce(r->>'totals', r::text), 300); exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('lead_revenue_summary totals (90d)', stage, v);
  begin select sum(coalesce((public.report_daily_flash(d, null)->>'leads_booked')::int, 0))::text into v from generate_series((current_date - 29)::timestamp, current_date::timestamp, interval '1 day') g(ts), lateral (select g.ts::date d) dd; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('daily_flash leads_booked (sum 30d)', stage, v);
  execute 'reset role';
  begin v := public.report_metric_actual('leads_booked', m, null, null, null, null)::text; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('metric_actual leads_booked (this month)', stage, v);
  select coalesce(sum(collected), 0)::text into v from clinic_reception.lead_revenue_rows(null, null);
  insert into lk_num values ('lead_revenue_rows collected (all time)', stage, v);
end $$;

-- old leads: statuses vs what counts now
insert into lk_num
select 'leads with a booked status (all time)', '4 info', count(*)::text from public.leads where current_status in ('booked', 'booked_on_system', 'service_done');
insert into lk_num
select 'of those, count as «جاب حجز» now', '4 info', count(*) filter (where public.lead_counts_booked(id))::text from public.leads where current_status in ('booked', 'booked_on_system', 'service_done');
insert into lk_num
select 'service_done leads / count as «جاب كشف» now', '4 info', count(*)::text || ' / ' || count(*) filter (where public.lead_counts_attended(id))::text from public.leads where current_status = 'service_done';
insert into lk_num
select 'leads with NO status but a lead-sourced booking', '4 info', count(*)::text from public.leads where current_status not in ('booked', 'booked_on_system', 'service_done') and public.lead_counts_booked(id);
insert into lk_num
select 'no-link leads with a booking date: CS on/before date (count, ج) / CS only after / no CS', '4 info',
       count(*) filter (where clinic_reception.lead_cs_contact_before(l.id, ((l.booking_date + 1)::timestamp at time zone 'Africa/Cairo')))::text || ' / ' ||
       count(*) filter (where not clinic_reception.lead_cs_contact_before(l.id, ((l.booking_date + 1)::timestamp at time zone 'Africa/Cairo'))
                          and clinic_reception.lead_cs_contact_before(l.id, 'infinity'::timestamptz))::text || ' / ' ||
       count(*) filter (where not clinic_reception.lead_cs_contact_before(l.id, 'infinity'::timestamptz))::text
  from public.leads l
 where l.booking_date is not null
   and not exists (select 1 from clinic_reception.attributions t join clinic_reception.appointments a on a.id = t.appointment_id and a.status <> 'cancelled'
                     join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live' where t.lead_id = l.id);
-- the owner's other option (main chat 7, 2026-12-04): legacy leads with no linked booking never count
create or replace function clinic_reception.lead_legacy_on() returns boolean language sql stable as $$ select false $$;
select set_config('lk.stage', '3 after, legacy off', true);
do $$ declare sa uuid; d1 date := current_date - 90; d2 date := current_date; m date := date_trunc('month', current_date)::date; r jsonb; v text; stage text := current_setting('lk.stage');
begin
  select coalesce(user_id, id) into sa from public.admins where active and role = 'super_admin' order by id limit 1;
  if sa is null then raise exception 'super_admin missing'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa::text, true);
  execute 'set local role authenticated';
  begin r := public.report_staff_productivity(d1, d2, null); v := r->'totals'->>'leads_booked'; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('staff_productivity leads_booked (90d)', stage, v);
  begin r := public.report_lead_response(d1, d2, null); v := r->'totals'->>'booked'; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('lead_response booked (90d)', stage, v);
  begin select sum(booked_leads)::text || ' / attended ' || sum(attended_leads)::text into v from public.ads_roi_by_campaign(d1, d2); exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('ads_roi booked / attended (90d)', stage, v);
  begin r := public.business_owner_snapshot('month'); v := coalesce(r->'leads'->>'booked', r::text); exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('business_owner_snapshot leads.booked (month)', stage, left(v, 200));
  begin select sum((e->>'booked')::int)::text || ' / attended ' || sum((e->>'attended')::int)::text into v from jsonb_array_elements(public.lead_booking_funnel(d1, d2)) e; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('lead_booking_funnel booked / attended (90d)', stage, v);
  begin select sum((e->>'booked')::int)::text into v from jsonb_array_elements(public.lead_booking_funnel_by(d1, d2, 'source')) e; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('lead_booking_funnel_by booked (90d)', stage, v);
  begin r := public.lead_revenue_summary(d1, d2, 'agent'); v := left(coalesce(r->>'totals', r::text), 300); exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('lead_revenue_summary totals (90d)', stage, v);
  begin select sum(coalesce((public.report_daily_flash(d, null)->>'leads_booked')::int, 0))::text into v from generate_series((current_date - 29)::timestamp, current_date::timestamp, interval '1 day') g(ts), lateral (select g.ts::date d) dd; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('daily_flash leads_booked (sum 30d)', stage, v);
  execute 'reset role';
  begin v := public.report_metric_actual('leads_booked', m, null, null, null, null)::text; exception when others then v := 'ERR ' || sqlerrm; end;
  insert into lk_num values ('metric_actual leads_booked (this month)', stage, v);
  select coalesce(sum(collected), 0)::text into v from clinic_reception.lead_revenue_rows(null, null);
  insert into lk_num values ('lead_revenue_rows collected (all time)', stage, v);
end $$;
insert into lk_num
select 'booked-status leads that count, legacy OFF', '4 info', count(*) filter (where public.lead_counts_booked(id))::text from public.leads where current_status in ('booked', 'booked_on_system', 'service_done');
create or replace function clinic_reception.lead_legacy_on() returns boolean language sql stable as $$ select true $$;
select kpi, stage, value from lk_num order by kpi, stage;
do $$ begin if exists (select 1 from lk_num where value like 'ERR %') then raise exception 'a KPI failed: %', (select string_agg(kpi || ' ' || stage || ': ' || value, '; ') from lk_num where value like 'ERR %'); end if; end $$;
-- ===== rollback body (verbatim) =====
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
-- ===== end of rollback body =====
do $$ declare bad text; begin
  select string_agg(fn, ', ') into bad from lk_def where pg_get_functiondef(fn::regprocedure) is distinct from def;
  if bad is not null then raise exception 'rollback did not restore: %', bad; end if;
  if to_regprocedure('public.lead_counts_booked(uuid)') is not null or to_regprocedure('clinic_reception.lead_legacy_on()') is not null then raise exception 'helpers not dropped'; end if;
end $$;
select 'rollback restores every definition' as check, true as ok;
rollback;
