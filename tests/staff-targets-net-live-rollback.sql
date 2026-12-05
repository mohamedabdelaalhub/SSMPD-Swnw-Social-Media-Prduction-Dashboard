-- Rule 9 live check for 20261205400000 «التارجت بالصافي». One transaction, ends in ROLLBACK, writes nothing.
-- Needs Finance's 20261205380000 (dept_net_month) applied first.
-- Before the migration is live:
--   sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261205400000_staff_targets_net.sql > /tmp/net_body.sql
--   psql -v ON_ERROR_STOP=1 -v body=/tmp/net_body.sql -f tests/staff-targets-net-live-rollback.sql
-- After it is live: -v body=/dev/null.
-- Also checks «التارجت من أول يناير»: target_start 2027-01-01, trial before it, no incentive due.
-- Prints, for this month and last month, every reception / nursing / customer-service person with revenue: revenue (before) → net
-- (after); the department rows of dept_net_month; then the checks (all t). Actors (no names): the owner, a reception login, a
-- nursing login.
begin;
\i :body
select (now() at time zone 'Africa/Cairo')::date as today, date_trunc('month', (now() at time zone 'Africa/Cairo')::date)::date as m0 \gset
select (date_trunc('month', :'m0'::date) - interval '1 month')::date as m_prev \gset
select (select a.user_id from public.admins a join public.report_target_approvers t on t.admin_id = a.id where a.active and a.user_id is not null order by a.id limit 1) as owner_user,
       (select a.user_id from public.admins a where a.active and a.user_id is not null and public.staff_target_dept(a.id) = 'reception' order by a.id limit 1) as rec_user,
       (select a.user_id from public.admins a where a.active and a.user_id is not null and public.staff_target_dept(a.id) = 'nursing' order by a.id limit 1) as nur_user \gset

create temp table nx(k text primary key, ok boolean, v text) on commit drop;
grant all on nx to authenticated;

-- department rows
select 'dept' as part, d.dept, d.revenue, d.performer_fees, d.cuts, d.supplies, d.overhead_share, d.net, d.provisional
  from clinic_finance.dept_net_month(:'m0'::date) d order by d.dept;

-- before (revenue) → after (net), per person, this month and last month
create temp table px on commit drop as
select g.m as month, x.metric, a.id as admin_id,
       public.staff_metric_actual_revenue(x.metric, g.m, least((g.m + interval '1 month' - interval '1 day')::date, :'today'::date), a.id) as before_revenue,
       public.staff_metric_actual(x.metric, g.m, least((g.m + interval '1 month' - interval '1 day')::date, :'today'::date), a.id) as after_net
  from (values (:'m0'::date), (:'m_prev'::date)) g(m),
       (values ('reception_collected', 'reception'), ('nursing_revenue', 'nursing'), ('cs_revenue', 'customer_service')) x(metric, dept),
       public.admins a
 where public.staff_target_dept(a.id) = x.dept;
select 'person' as part, month, metric, left(admin_id::text, 8) as admin, before_revenue, after_net from px where before_revenue <> 0 order by month, metric, admin_id;

-- 0. customer-service revenue before (old rule: booking agent / assigned_to, any booking) → after (lead-sourced only, responsible
--    CS employee — owner «أيوه، الحجز من الليد يتحسب لخدمة العملاء»), per CS employee, last month and this month
select 'cs' as part, g.m as month, left(a.id::text, 8) as admin,
       (select coalesce(sum(r.collected), 0) from clinic_reception.lead_revenue_rows(g.m, least((g.m + interval '1 month' - interval '1 day')::date, :'today'::date)) r
          left join public.leads l on l.id = r.lead_id
         where coalesce(clinic_reception.lead_booking_agent(r.appointment_id), l.assigned_to) = a.id) as old_rule,
       public.staff_metric_actual_revenue('cs_revenue', g.m, least((g.m + interval '1 month' - interval '1 day')::date, :'today'::date), a.id) as new_rule
  from (values (:'m_prev'::date), (:'m0'::date)) g(m), public.admins a
 where public.staff_target_dept(a.id) = 'customer_service' order by g.m, a.id;
select 'cs_total' as part, g.m as month,
       (select coalesce(sum(r.collected), 0) from clinic_reception.lead_revenue_rows(g.m, least((g.m + interval '1 month' - interval '1 day')::date, :'today'::date)) r) as all_lead_collected,
       (select coalesce(sum(r.collected), 0) from clinic_reception.lead_revenue_rows(g.m, least((g.m + interval '1 month' - interval '1 day')::date, :'today'::date)) r
         where clinic_reception.lead_sourced(r.appointment_id)) as lead_sourced_collected,
       (select coalesce(sum(r.collected), 0) from clinic_reception.lead_revenue_rows(g.m, least((g.m + interval '1 month' - interval '1 day')::date, :'today'::date)) r
         where clinic_reception.lead_sourced(r.appointment_id) and clinic_reception.lead_cs_responsible(r.appointment_id, r.lead_id) is not null) as credited_to_cs
  from (values (:'m_prev'::date), (:'m0'::date)) g(m);
insert into nx select 'cs_credited_le_sourced', bool_and(c <= s), string_agg(c || '/' || s, ', ')
  from (select (select coalesce(sum(r.collected), 0) from clinic_reception.lead_revenue_rows(g.m, :'today'::date) r where clinic_reception.lead_sourced(r.appointment_id)
                 and clinic_reception.lead_cs_responsible(r.appointment_id, r.lead_id) is not null) c,
               (select coalesce(sum(r.collected), 0) from clinic_reception.lead_revenue_rows(g.m, :'today'::date) r where clinic_reception.lead_sourced(r.appointment_id)) s
          from (values (:'m_prev'::date), (:'m0'::date)) g(m)) x;

-- 1. per person: net = revenue × net(D) / revenue(D); department sums match dept_net_month
insert into nx
select 'person_ratio_' || to_char(p.month, 'YYYYMM'), bool_and(abs(p.after_net - round(p.before_revenue * case when d.revenue = 0 then 0 else d.net / d.revenue end, 2)) <= 0.01), count(*)::text
  from px p join lateral clinic_finance.dept_net_month(p.month) d on d.dept = public.staff_money_dept(p.metric) group by p.month;
insert into nx
select 'dept_revenue_sum_' || to_char(p.month, 'YYYYMM'), bool_and(abs(s.rev - d.revenue) <= 0.01), string_agg(public.staff_money_dept(s.metric) || ' ' || s.rev || '/' || d.revenue, ', ')
  from (select month, metric, sum(before_revenue) rev from px group by 1, 2) s join px p on p.month = s.month and p.metric = s.metric
  join lateral clinic_finance.dept_net_month(s.month) d on d.dept = public.staff_money_dept(s.metric) group by p.month;
insert into nx select 'counts_unchanged', public.staff_metric_actual('reception_arrivals', :'m0'::date, :'today'::date, a.id) = public.staff_metric_actual_revenue('reception_arrivals', :'m0'::date, :'today'::date, a.id), 'arrivals'
  from public.admins a where a.active and public.staff_target_dept(a.id) = 'reception' order by a.id limit 1;
-- «التارجت من أول يناير» (owner 2026-12-05): before target_start = trial (numbers kept, nothing reached, no incentive due)
insert into nx select 'target_start_2027', target_start = date '2027-01-01', target_start::text from public.staff_commitment_settings where id;
insert into nx select 'trial_flag_' || g.k, bool_and(((public.staff_targets_for_admin(a.id, g.k, :'today'::date))->>'trial')::boolean
         = (((public.staff_targets_for_admin(a.id, g.k, :'today'::date))->>'from')::date < date '2027-01-01')), count(*)::text
  from public.admins a, (values ('month'), ('year')) g(k) where a.active and public.staff_target_dept(a.id) is not null group by g.k;
insert into nx select 'trial_nothing_reached', not exists (select 1 from public.admins a, jsonb_array_elements(public.staff_targets_for_admin(a.id, 'month', :'today'::date)->'incentives') x
  where a.active and public.staff_target_dept(a.id) is not null and (x->>'reached')::boolean and :'today'::date < date '2027-01-01'), 'month';
insert into nx select 'no_incentive_due_before_jan', public.staff_incentives_due(:'m_prev'::date) = '[]'::jsonb or :'m_prev'::date >= date '2027-01-01',
  left(public.staff_incentives_due(:'m_prev'::date)::text, 200);
insert into nx select 'label_net', public.report_metric_meta('reception_collected')->>'label' like 'صافي الربح بعد المصاريف — %', public.report_metric_meta('reception_collected')->>'label';

-- 2. «إزاي بيتحسب» as each role
select set_config('request.jwt.claims', json_build_object('sub', :'rec_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ declare b jsonb := public.staff_net_breakdown(null); begin
  insert into nx values ('reception_breakdown', (b->>'amounts')::boolean and b ? 'net' and b ? 'overhead_share', b::text); end $$;
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'nur_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ declare b jsonb := public.staff_net_breakdown(null); begin
  insert into nx values ('nursing_no_money', not (b->>'amounts')::boolean and not b ? 'revenue' and not b ? 'net', b::text); end $$;
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'owner_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ declare b jsonb := public.staff_net_breakdown(null); x jsonb := public.staff_targets_board(null); begin
  insert into nx values ('owner_breakdown', b->>'scope' = 'all' and jsonb_array_length(b->'depts') = 3, left(b::text, 200));
  insert into nx values ('board_runs', x ? 'depts', 'board'); end $$;
reset role;

select 'result' as part, k, ok, left(v, 300) as v from nx order by k;
select 'all_ok' as part, bool_and(ok) from nx;
rollback;
