-- The bodies on main (all migrations up to 20261228180000) of the functions 20270103520000 changes, and the helpers they call. Used by tests/reports-branch-lock-sql.cjs.
CREATE OR REPLACE FUNCTION public.active_branch_id()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); mine uuid[] := public.my_branch_ids(); picked uuid;
begin
  select a.branch_id into picked from public.admin_active_branch a where a.admin_id = me and a.branch_id = any(mine);
  return coalesce(picked, case when cardinality(mine) = 1 then mine[1] end);
end$function$
;
CREATE OR REPLACE FUNCTION public.my_branch_ids()
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id();
begin
  if me is null then return '{}'::uuid[]; end if;
  if public.sees_all_branches() then return (select coalesce(array_agg(id order by sort), '{}') from clinic_finance.branch_list where active); end if;
  return coalesce((select array_agg(ab.branch_id order by b.sort) from public.admin_branches ab join clinic_finance.branch_list b on b.id = ab.branch_id and b.active
                    where ab.admin_id = me), array[public.default_branch_id()]);
end$function$
;
CREATE OR REPLACE FUNCTION public.report_ad_funnel(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('ad_funnel');
  perform public.report_check_period(p_from, p_to);
  with ads as (
    select coalesce(campaign_id, 'none') campaign_id, max(campaign_name) campaign, sum(spend) spend, sum(impressions) impressions, sum(clicks) clicks,
           sum(msg_started) messages, sum(leads) leads
      from public.meta_ads_daily where day between p_from and p_to and (p_branch is null or p_branch = public.default_branch_id()) group by coalesce(campaign_id, 'none')),
  bk as (
    select t.campaign_id, count(*) bookings, count(*) filter (where a.status in ('arrived', 'completed')) attended,
           coalesce(sum((select sum(round(o.price * o.quantity * (1 - o.discount / 100), 2)) from clinic_reception.visits vs
                     join clinic_reception.orders o on o.visit_id = vs.id and o.status = 'completed' where vs.appointment_id = a.id)), 0) revenue
      from clinic_reception.attributions t join clinic_reception.appointments a on a.id = t.appointment_id
      join public.report_workspaces(p_branch) w on w.workspace_id = a.workspace_id
     where t.campaign_id is not null and coalesce(a.source, '') <> 'sandbox' and (a.created_at at time zone 'Africa/Cairo')::date between p_from and p_to group by t.campaign_id),
  r as (
    select coalesce(ads.campaign, bk.campaign_id) campaign, coalesce(ads.spend, 0) spend, coalesce(ads.impressions, 0) impressions, coalesce(ads.clicks, 0) clicks,
           coalesce(ads.messages, 0) messages, coalesce(ads.leads, 0) leads, coalesce(bk.bookings, 0) bookings, coalesce(bk.attended, 0) attended,
           coalesce(bk.revenue, 0) revenue
      from ads full join bk on bk.campaign_id = ads.campaign_id)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(r) || jsonb_build_object(
              'cost_per_lead', case when leads > 0 then round(spend / leads, 2) end,
              'cost_per_booking', case when bookings > 0 then round(spend / bookings, 2) end,
              'roas', case when spend > 0 then round(revenue / spend, 2) end) order by spend desc, campaign) from r), '[]'::jsonb),
    'totals', (select jsonb_build_object('spend', coalesce(sum(spend), 0), 'impressions', coalesce(sum(impressions), 0), 'clicks', coalesce(sum(clicks), 0),
              'messages', coalesce(sum(messages), 0), 'leads', coalesce(sum(leads), 0), 'bookings', coalesce(sum(bookings), 0), 'attended', coalesce(sum(attended), 0),
              'revenue', coalesce(sum(revenue), 0),
              'cost_per_booking', case when sum(bookings) > 0 then round(sum(spend) / sum(bookings), 2) end,
              'roas', case when sum(spend) > 0 then round(sum(revenue) / sum(spend), 2) end) from r))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_adjustments_log(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_kind text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('adjustments_log');
  perform public.report_check_period(p_from, p_to);
  with x as (
    select ws.branch_name branch, (r.created_at at time zone 'Africa/Cairo')::date as day, r.kind, r.amount, r.reason, r.status,
           c.name requested_by, rv.name reviewed_by, 'reception' source
      from clinic_reception.requests r
      join public.report_workspaces(p_branch) ws on ws.workspace_id = r.workspace_id
      left join public.admins c on c.id = r.created_by
      left join public.admins rv on rv.id = r.reviewed_by
     where r.kind in ('refund', 'credit_note', 'service_void', 'package_cancel', 'method_fix', 'claim_contractual', 'claim_loss')
       and (r.created_at at time zone 'Africa/Cairo')::date between p_from and p_to
    union all
    select ws.branch_name, (o.created_at at time zone 'Africa/Cairo')::date, 'discount',
           round(o.price * o.quantity * d.percent / 100, 2), d.reason, d.status, c.name, rv.name, 'reception'
      from clinic_reception.discount_requests d
      join clinic_reception.orders o on o.id = d.order_id
      join public.report_workspaces(p_branch) ws on ws.workspace_id = d.workspace_id
      left join public.admins c on c.id = d.created_by
      left join public.admins rv on rv.id = d.reviewed_by
     where (o.created_at at time zone 'Africa/Cairo')::date between p_from and p_to
    union all
    select null, (r.created_at at time zone 'Africa/Cairo')::date, 'finance_' || r.kind, r.amount, r.reason, r.status,
           c.name, rv.name, 'finance'
      from clinic_finance.requests r
      left join public.admins c on c.id = r.created_by
      left join public.admins rv on rv.id = r.reviewed_by
     where p_branch is null and r.kind in ('refund', 'void')
       and (r.created_at at time zone 'Africa/Cairo')::date between p_from and p_to),
  f as (select * from x where p_kind is null or kind = p_kind)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(f) order by day desc, kind) from f), '[]'::jsonb),
    'by_kind', coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'count', n, 'amount', a, 'approved', ap) order by a desc)
                           from (select kind, count(*) n, sum(amount) a, coalesce(sum(amount) filter (where status = 'approved'), 0) ap from f group by kind) k), '[]'::jsonb),
    'totals', (select jsonb_build_object('count', count(*), 'amount', coalesce(sum(amount), 0),
              'approved', coalesce(sum(amount) filter (where status = 'approved'), 0),
              'pending', count(*) filter (where status = 'pending')) from f))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_ar_aging(p_as_of date DEFAULT NULL::date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare d date := coalesce(p_as_of, (now() at time zone 'Africa/Cairo')::date); v jsonb;
begin
  perform public.report_require('ar_aging');
  with c as (select *, d - day age from public.report_claims(p_branch) where day <= d and outstanding > 0),
  g as (
    select entity, entity_kind, count(*) claims,
           coalesce(sum(outstanding) filter (where age <= 30), 0) b0_30,
           coalesce(sum(outstanding) filter (where age between 31 and 60), 0) b31_60,
           coalesce(sum(outstanding) filter (where age between 61 and 90), 0) b61_90,
           coalesce(sum(outstanding) filter (where age > 90), 0) b90_plus,
           sum(outstanding) total, sum(allowance) allowance, max(age) oldest_days
      from c group by entity_id, entity, entity_kind)
  select jsonb_build_object(
    'as_of', d,
    'rows', coalesce((select jsonb_agg(to_jsonb(g) order by total desc, entity) from g), '[]'::jsonb),
    'totals', (select jsonb_build_object('claims', coalesce(sum(claims), 0), 'b0_30', coalesce(sum(b0_30), 0), 'b31_60', coalesce(sum(b31_60), 0),
              'b61_90', coalesce(sum(b61_90), 0), 'b90_plus', coalesce(sum(b90_plus), 0), 'total', coalesce(sum(total), 0),
              'allowance', coalesce(sum(allowance), 0)) from g))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_attendance_summary(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; today date := (now() at time zone 'Africa/Cairo')::date; v_now timestamptz := now(); v_to date;
begin
  perform public.report_require('attendance_summary');
  perform public.report_check_period(p_from, p_to);
  v_to := least(p_to, today);
  with ev as (
    select g.d::date as day, e.person_id, e.exp_start, e.exp_end, e.first_in, e.status, coalesce(e.late_min, 0) late_min, coalesce(e.excused, false) excused
      from generate_series(p_from, v_to, interval '1 day') g(d), lateral clinic_people.attendance_eval(g.d::date, v_now) e
     where v_to >= p_from),
  x as (
    select ev.*, (select max(d.ts) from clinic_people.device_punches d
                    join clinic_people.device_user_map m on m.device_id = d.device_id and m.device_user_id = d.device_user_id
                   where m.person_id = ev.person_id and d.punch in (1, 5) and ev.first_in is not null
                     and d.ts >= ev.first_in and d.ts <= ev.exp_end + interval '6 hours') as last_out
      from ev),
  g as (
    select x.person_id, p.full_name, p.department,
           count(*) filter (where x.status not in ('upcoming', 'leave', 'unmapped')) scheduled_days,
           count(*) filter (where x.status not in ('upcoming', 'leave', 'unmapped') and (x.first_in is not null or x.status = 'mission')) attended_days,
           count(*) filter (where x.status = 'absent') absent_days,
           count(*) filter (where x.status = 'late' and not x.excused) late_days,
           coalesce(sum(x.late_min) filter (where x.status = 'late' and not x.excused), 0) late_minutes,
           coalesce(sum(floor(extract(epoch from (x.exp_end - x.last_out)) / 60))
                    filter (where x.status <> 'mission' and x.last_out is not null and x.last_out < x.exp_end), 0) early_minutes,
           count(*) filter (where x.status = 'leave') leave_days,
           count(*) filter (where x.status = 'mission') mission_days,
           count(*) filter (where x.status = 'unmapped') unmapped_days
      from x join clinic_people.people p on p.id = x.person_id
     group by x.person_id, p.full_name, p.department),
  ot as (select person_id, sum(coalesce(approved_minutes, minutes)) minutes from clinic_people.overtime_requests
          where status = 'approved' and day between p_from and p_to group by person_id),
  ded as (select person_id, sum(amount) amount from clinic_people.pay_adjustments
           where kind = 'deduction' and status = 'approved' and month between date_trunc('month', p_from)::date and p_to group by person_id),
  ids as (select person_id from g union select person_id from ot union select person_id from ded),
  r as (select i.person_id, coalesce(g.full_name, p.full_name) full_name, coalesce(g.department, p.department) department,
               coalesce(g.scheduled_days, 0) scheduled_days, coalesce(g.attended_days, 0) attended_days, coalesce(g.absent_days, 0) absent_days,
               coalesce(g.late_days, 0) late_days, coalesce(g.late_minutes, 0) late_minutes, coalesce(g.early_minutes, 0) early_minutes,
               coalesce(g.leave_days, 0) leave_days, coalesce(g.mission_days, 0) mission_days, coalesce(g.unmapped_days, 0) unmapped_days,
               coalesce(ot.minutes, 0) overtime_minutes, coalesce(ded.amount, 0) deductions
          from ids i join clinic_people.people p on p.id = i.person_id
          left join g on g.person_id = i.person_id left join ot on ot.person_id = i.person_id left join ded on ded.person_id = i.person_id)
  select jsonb_build_object('scope', 'company', 'source', 'fingerprint',
    'rows', coalesce((select jsonb_agg(to_jsonb(r) - 'person_id' order by absent_days desc, late_minutes desc, full_name) from r), '[]'::jsonb),
    'totals', (select jsonb_build_object('people', count(*), 'scheduled_days', coalesce(sum(scheduled_days), 0), 'attended_days', coalesce(sum(attended_days), 0),
              'absent_days', coalesce(sum(absent_days), 0), 'late_days', coalesce(sum(late_days), 0), 'late_minutes', coalesce(sum(late_minutes), 0),
              'early_minutes', coalesce(sum(early_minutes), 0), 'overtime_minutes', coalesce(sum(overtime_minutes), 0), 'deductions', coalesce(sum(deductions), 0),
              'leave_days', coalesce(sum(leave_days), 0), 'mission_days', coalesce(sum(mission_days), 0), 'unmapped_days', coalesce(sum(unmapped_days), 0)) from r))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_avg_case_value(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; f_dim text := case when p_filters->>'dim' = 'doctor' then 'doctor' else 'specialty' end;
        q_from date := greatest((p_from - interval '1 month')::date, date '2020-01-01'); q_to date := greatest((p_to - interval '1 month')::date, date '2020-01-01');
begin
  perform public.report_require('avg_case_value');
  perform public.report_check_period_long(p_from, p_to);
  with cur as (select *, coalesce(case f_dim when 'doctor' then provider_name else specialty end, '—') k from public.report_case_lines_f(p_from, p_to, p_branch, coalesce(p_filters, '{}'::jsonb))),
  prv as (select *, coalesce(case f_dim when 'doctor' then provider_name else specialty end, '—') k from public.report_case_lines_f(q_from, q_to, p_branch, coalesce(p_filters, '{}'::jsonb))),
  a as (select k, count(distinct visit_id) cases, sum(net) net from cur group by k),
  b as (select k, count(distinct visit_id) cases, sum(net) net from prv group by k)
  select jsonb_build_object(
    'dim', f_dim, 'previous', jsonb_build_object('from', q_from, 'to', q_to),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('name', a.k, 'cases', a.cases, 'net', a.net, 'avg', round(a.net / a.cases, 2),
              'prev_avg', case when b.cases > 0 then round(b.net / b.cases, 2) end,
              'pct', case when b.cases > 0 and b.net > 0 then round(((a.net / a.cases) - (b.net / b.cases)) * 100 / (b.net / b.cases), 1) end)
              order by a.net / a.cases desc, a.k) from a left join b on b.k = a.k where a.cases > 0), '[]'::jsonb),
    'totals', (select jsonb_build_object('cases', count(distinct visit_id), 'net', coalesce(sum(net), 0),
              'avg', case when count(distinct visit_id) > 0 then round(sum(net) / count(distinct visit_id), 2) end) from cur)
           || (select jsonb_build_object('prev_cases', count(distinct visit_id), 'prev_avg', case when count(distinct visit_id) > 0 then round(sum(net) / count(distinct visit_id), 2) end) from prv),
    'options', public.report_case_options(p_branch))
    into v;
  v := jsonb_set(v, '{totals,pct}', to_jsonb(case when (v->'totals'->>'prev_avg')::numeric > 0
         then round(((v->'totals'->>'avg')::numeric - (v->'totals'->>'prev_avg')::numeric) * 100 / (v->'totals'->>'prev_avg')::numeric, 1) end));
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_balance_sheet(p_as_of date DEFAULT NULL::date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare d date := coalesce(p_as_of, (now() at time zone 'Africa/Cairo')::date); v jsonb;
begin
  perform public.report_require('balance_sheet');
  with g as (
    select account, account_name, kind, parent_name,
           sum(case when kind in ('asset', 'expense') then debit - credit else credit - debit end) bal
      from public.report_gl(null) where day <= d group by account, account_name, kind, parent_name),
  t as (select coalesce(sum(bal) filter (where kind = 'asset'), 0) assets, coalesce(sum(bal) filter (where kind = 'liability'), 0) liabilities,
               coalesce(sum(bal) filter (where kind = 'equity'), 0) equity,
               coalesce(sum(bal) filter (where kind = 'income'), 0) - coalesce(sum(bal) filter (where kind = 'expense'), 0) earnings from g)
  select jsonb_build_object(
    'as_of', d, 'scope', 'company',
    'rows', coalesce((select jsonb_agg(jsonb_build_object('section', kind, 'group', parent_name, 'account', account, 'name', account_name, 'balance', round(bal, 2))
              order by case kind when 'asset' then 1 when 'liability' then 2 else 3 end, account)
              from g where kind in ('asset', 'liability', 'equity') and bal <> 0), '[]'::jsonb),
    'totals', (select jsonb_build_object('assets', assets, 'liabilities', liabilities, 'equity', equity, 'earnings', earnings,
              'liabilities_equity', liabilities + equity + earnings, 'difference', round(assets - (liabilities + equity + earnings), 2)) from t))
    || public.report_gl_health(null)
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_branch_pnl(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; prev_from date := p_from - (p_to - p_from + 1); prev_to date := p_from - 1;
begin
  perform public.report_require('branch_pnl');
  perform public.report_check_period(p_from, p_to);
  with g as (
    select account, account_name, kind, parent_name, public.report_section(account, kind) section, in_branch,
           sum(case when kind = 'income' then credit - debit else debit - credit end) filter (where day between p_from and p_to) cur,
           sum(case when kind = 'income' then credit - debit else debit - credit end) filter (where day between prev_from and prev_to) prev
      from public.report_gl(p_branch) where kind in ('income', 'expense') and day between prev_from and p_to
     group by account, account_name, kind, parent_name, in_branch),
  b as (select * from g where in_branch),
  s as (select section, coalesce(sum(cur), 0) cur, coalesce(sum(prev), 0) prev from b group by section)
  select jsonb_build_object(
    'previous', jsonb_build_object('from', prev_from, 'to', prev_to),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('section', section, 'group', parent_name, 'account', account, 'name', account_name,
              'current', round(coalesce(cur, 0), 2), 'previous', round(coalesce(prev, 0), 2))
              order by case section when 'revenue' then 1 when 'cost_of_services' then 2 when 'gna' then 3 else 4 end, account)
              from b where coalesce(cur, 0) <> 0 or coalesce(prev, 0) <> 0), '[]'::jsonb),
    'totals', (select jsonb_build_object(
              'revenue', coalesce(sum(cur) filter (where section = 'revenue'), 0), 'revenue_prev', coalesce(sum(prev) filter (where section = 'revenue'), 0),
              'cost', coalesce(sum(cur) filter (where section = 'cost_of_services'), 0), 'cost_prev', coalesce(sum(prev) filter (where section = 'cost_of_services'), 0),
              'gna', coalesce(sum(cur) filter (where section = 'gna'), 0), 'gna_prev', coalesce(sum(prev) filter (where section = 'gna'), 0),
              'other', coalesce(sum(cur) filter (where section = 'other_expense'), 0), 'other_prev', coalesce(sum(prev) filter (where section = 'other_expense'), 0)) from s),
    'unallocated', case when p_branch is null then null else (select jsonb_build_object(
              'revenue', coalesce(sum(cur) filter (where kind = 'income'), 0), 'expense', coalesce(sum(cur) filter (where kind = 'expense'), 0))
              from g where not in_branch) end)
    || public.report_gl_health(p_branch)
    into v;
  v := jsonb_set(v, '{totals}', (v->'totals') || jsonb_build_object(
         'gross', (v->'totals'->>'revenue')::numeric - (v->'totals'->>'cost')::numeric,
         'gross_prev', (v->'totals'->>'revenue_prev')::numeric - (v->'totals'->>'cost_prev')::numeric,
         'net', (v->'totals'->>'revenue')::numeric - (v->'totals'->>'cost')::numeric - (v->'totals'->>'gna')::numeric - (v->'totals'->>'other')::numeric,
         'net_prev', (v->'totals'->>'revenue_prev')::numeric - (v->'totals'->>'cost_prev')::numeric - (v->'totals'->>'gna_prev')::numeric - (v->'totals'->>'other_prev')::numeric));
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_case_filters(p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if not (public.report_allowed('case_statement') or public.report_allowed('cases_by_employee') or public.report_allowed('cases_compare')
          or public.report_allowed('revenue_by_doctor')) then
    raise exception 'ليس لديك صلاحية لهذا التقرير';
  end if;
  return public.report_case_options(p_branch);
end $function$
;
CREATE OR REPLACE FUNCTION public.report_case_statement(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; f_spec text := nullif(p_filters->>'specialty', ''); f_doc uuid := public.report_filter_uuid(p_filters, 'provider_id');
        f_emp uuid := public.report_filter_uuid(p_filters, 'employee_id');
begin
  perform public.report_require('case_statement');
  perform public.report_check_period_long(p_from, p_to);
  with l as (
    select * from public.report_case_lines(p_from, p_to, p_branch) x
     where (f_spec is null or x.specialty = f_spec) and (f_doc is null or x.provider_id = f_doc) and (f_emp is null or x.employee_id = f_emp)),
  r as (select * from l order by done_at desc, order_id limit 3000)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(jsonb_build_object('day', day, 'at', done_at, 'patient_file', patient_file, 'service', service_name,
              'specialty', specialty, 'doctor', provider_name, 'employee', coalesce(employee_name, '—'), 'gross', gross, 'discount', discount,
              'net', net, 'pay_method', pay_method, 'payer_kind', payer_kind, 'branch', branch_name) order by done_at desc, order_id) from r), '[]'::jsonb),
    'totals', (select jsonb_build_object('cases', count(distinct visit_id), 'services', count(*), 'gross', coalesce(sum(gross), 0),
              'discount', coalesce(sum(discount), 0), 'net', coalesce(sum(net), 0)) from l),
    'shown', (select count(*) from r),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_cases_by_department(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  perform public.report_require('cases_by_department');
  perform public.report_check_period_long(p_from, p_to);
  return public.report_case_breakdown('specialty', p_from, p_to, p_branch, coalesce(p_filters, '{}'::jsonb));
end $function$
;
CREATE OR REPLACE FUNCTION public.report_cases_by_doctor(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  perform public.report_require('cases_by_doctor');
  perform public.report_check_period_long(p_from, p_to);
  return public.report_case_breakdown('doctor', p_from, p_to, p_branch, coalesce(p_filters, '{}'::jsonb));
end $function$
;
CREATE OR REPLACE FUNCTION public.report_cases_by_employee(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; f_spec text := nullif(p_filters->>'specialty', ''); f_doc uuid := public.report_filter_uuid(p_filters, 'provider_id');
        f_emp uuid := public.report_filter_uuid(p_filters, 'employee_id');
        f_grp text := case when p_filters->>'group' in ('day', 'month') then p_filters->>'group' else 'total' end;
begin
  perform public.report_require('cases_by_employee');
  perform public.report_check_period_long(p_from, p_to);
  with l as (
    select x.*, case f_grp when 'day' then x.day::text when 'month' then to_char(x.day, 'YYYY-MM') end period
      from public.report_case_lines(p_from, p_to, p_branch) x
     where (f_spec is null or x.specialty = f_spec) and (f_doc is null or x.provider_id = f_doc) and (f_emp is null or x.employee_id = f_emp)),
  g as (
    select employee_id, coalesce(max(employee_name), '—') employee, period, count(distinct visit_id) cases, count(*) services,
           sum(gross) gross, sum(discount) discount, sum(net) net
      from l group by employee_id, period)
  select jsonb_build_object(
    'group', f_grp,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('employee_id', employee_id, 'employee', employee, 'period', period, 'cases', cases,
              'services', services, 'gross', gross, 'discount', discount, 'net', net,
              'discount_pct', case when gross > 0 then round(discount * 100 / gross, 1) end) order by period, net desc) from g), '[]'::jsonb),
    'totals', (select jsonb_build_object('cases', count(distinct visit_id), 'services', count(*), 'gross', coalesce(sum(gross), 0),
              'discount', coalesce(sum(discount), 0), 'net', coalesce(sum(net), 0),
              'discount_pct', case when sum(gross) > 0 then round(sum(discount) * 100 / sum(gross), 1) end) from l),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_cases_compare(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; f_spec text := nullif(p_filters->>'specialty', ''); f_doc uuid := public.report_filter_uuid(p_filters, 'provider_id');
        f_emp uuid := public.report_filter_uuid(p_filters, 'employee_id');
        f_mode text := case when p_filters->>'mode' = 'year' then 'year' else 'month' end;
        f_dim text := case when p_filters->>'dim' = 'doctor' then 'doctor' else 'specialty' end;
        q_from date; q_to date;
begin
  perform public.report_require('cases_compare');
  perform public.report_check_period_long(p_from, p_to);
  q_from := (p_from - case f_mode when 'year' then interval '1 year' else interval '1 month' end)::date;
  q_to   := (p_to   - case f_mode when 'year' then interval '1 year' else interval '1 month' end)::date;
  if q_from < date '2020-01-01' then q_from := date '2020-01-01'; end if;
  if q_to < q_from then q_to := q_from; end if;
  with cur as (
    select coalesce(case f_dim when 'doctor' then x.provider_name else x.specialty end, '—') k, x.visit_id, x.net
      from public.report_case_lines(p_from, p_to, p_branch) x
     where (f_spec is null or x.specialty = f_spec) and (f_doc is null or x.provider_id = f_doc) and (f_emp is null or x.employee_id = f_emp)),
  prv as (
    select coalesce(case f_dim when 'doctor' then x.provider_name else x.specialty end, '—') k, x.visit_id, x.net
      from public.report_case_lines(q_from, q_to, p_branch) x
     where (f_spec is null or x.specialty = f_spec) and (f_doc is null or x.provider_id = f_doc) and (f_emp is null or x.employee_id = f_emp)),
  a as (select k, count(distinct visit_id) c, sum(net) n from cur group by k),
  b as (select k, count(distinct visit_id) c, sum(net) n from prv group by k),
  j as (select coalesce(a.k, b.k) k, coalesce(a.c, 0) c1, coalesce(b.c, 0) c0, coalesce(a.n, 0) n1, coalesce(b.n, 0) n0 from a full join b on a.k = b.k)
  select jsonb_build_object(
    'mode', f_mode, 'dim', f_dim, 'previous', jsonb_build_object('from', q_from, 'to', q_to),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('name', k, 'cases_cur', c1, 'cases_prev', c0,
              'cases_pct', case when c0 > 0 then round((c1 - c0) * 100.0 / c0, 1) end, 'net_cur', n1, 'net_prev', n0,
              'net_pct', case when n0 > 0 then round((n1 - n0) * 100 / n0, 1) end) order by n1 desc, k) from j), '[]'::jsonb),
    'totals', (select jsonb_build_object('cases_cur', (select count(distinct visit_id) from cur), 'cases_prev', (select count(distinct visit_id) from prv),
              'net_cur', (select coalesce(sum(net), 0) from cur), 'net_prev', (select coalesce(sum(net), 0) from prv))),
    'options', public.report_case_options(p_branch))
    into v;
  v := jsonb_set(v, '{totals}', (v->'totals') || jsonb_build_object(
         'cases_pct', case when (v->'totals'->>'cases_prev')::numeric > 0 then round(((v->'totals'->>'cases_cur')::numeric - (v->'totals'->>'cases_prev')::numeric) * 100 / (v->'totals'->>'cases_prev')::numeric, 1) end,
         'net_pct', case when (v->'totals'->>'net_prev')::numeric > 0 then round(((v->'totals'->>'net_cur')::numeric - (v->'totals'->>'net_prev')::numeric) * 100 / (v->'totals'->>'net_prev')::numeric, 1) end));
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_cash_closing(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('cash_closing');
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from > 366 then raise exception 'راجع الفترة'; end if;
  with s as (
    select sh.id, ws.branch_name, r.name register_name, ca.name cashier, sh.opened_at, sh.closed_at, sh.status,
           sh.expected, sh.counted, sh.difference, rv.name reviewer,
           coalesce(sum(p.amount) filter (where p.method = 'cash'), 0) cash,
           coalesce(sum(p.amount) filter (where p.method = 'pos'), 0) pos,
           coalesce(sum(p.amount) filter (where p.method in ('instapay', 'wallet')), 0) instapay,
           coalesce(sum(p.amount) filter (where p.method = 'bank'), 0) bank
      from clinic_reception.shifts sh
      join public.report_workspaces(p_branch) ws on ws.workspace_id = sh.workspace_id
      join clinic_reception.registers r on r.id = sh.register_id
      left join public.admins ca on ca.id = sh.cashier_id
      left join public.admins rv on rv.id = sh.reviewed_by
      left join (select y.method, y.amount, y.shift_id sid from clinic_reception.payments y where y.shift_id is not null
                 union all
                 select y.method, y.amount, (select z.id from clinic_reception.shifts z where z.workspace_id = y.workspace_id
                     and z.finance_shift_id = clinic_finance.no_shift_payment_shift(y.created_by, y.created_at) order by z.id limit 1)
                   from clinic_reception.payments y where y.shift_id is null and y.method <> 'cash' and y.created_at >= p_from::timestamp at time zone 'Africa/Cairo') p on p.sid = sh.id
     where (sh.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to
     group by sh.id, ws.branch_name, r.name, ca.name, rv.name)
  select jsonb_build_object(
    'rows', coalesce(jsonb_agg(jsonb_build_object('branch', branch_name, 'register', register_name, 'cashier', cashier,
              'opened_at', opened_at, 'closed_at', closed_at, 'status', status, 'cash', cash, 'pos', pos, 'instapay', instapay, 'bank', bank,
              'expected', expected, 'counted', counted, 'difference', difference, 'reviewer', reviewer) order by opened_at desc), '[]'::jsonb),
    'totals', jsonb_build_object('shifts', count(*), 'cash', coalesce(sum(cash), 0), 'pos', coalesce(sum(pos), 0), 'instapay', coalesce(sum(instapay), 0),
              'bank', coalesce(sum(bank), 0), 'expected', coalesce(sum(expected), 0), 'counted', coalesce(sum(counted), 0),
              'difference', coalesce(sum(difference), 0), 'short_shifts', count(*) filter (where difference < 0)))
    into v from s;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_cash_flow(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('cash_flow');
  perform public.report_check_period(p_from, p_to);
  with gl as (select r.*, (r.account like '111%' or r.account in (select code from clinic_finance.cash_accounts)) is_cash from public.report_gl(p_branch) r where r.in_branch),
  cash as (select entry_id, sum(debit - credit) net from gl where is_cash and day between p_from and p_to group by entry_id),
  other as (
    select g.entry_id, g.account, g.account_name, g.kind, (g.credit - g.debit) amt
      from gl g join cash c on c.entry_id = g.entry_id where not g.is_cash),
  w as (select x.entry_id, sum(abs(x.amt)) total from other x join cash k on k.entry_id = x.entry_id where sign(x.amt) = sign(k.net) group by x.entry_id),
  alloc as (
    select o.account, o.account_name,
           case when o.account like '12%' then 'investing' when o.kind = 'equity' or o.account like '22%' then 'financing' else 'operating' end activity,
           c.net * abs(o.amt) / nullif(w.total, 0) amount
      from other o join cash c on c.entry_id = o.entry_id join w on w.entry_id = o.entry_id
     where sign(o.amt) = sign(c.net)),
  g as (select activity, account, account_name, sum(amount) filter (where amount > 0) inflow, -sum(amount) filter (where amount < 0) outflow
          from alloc group by activity, account, account_name),
  bal as (select coalesce(sum(debit - credit) filter (where day < p_from), 0) opening, coalesce(sum(debit - credit) filter (where day <= p_to), 0) closing
            from gl where is_cash)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(jsonb_build_object('activity', activity, 'account', account, 'name', account_name,
              'inflow', round(coalesce(inflow, 0), 2), 'outflow', round(coalesce(outflow, 0), 2), 'net', round(coalesce(inflow, 0) - coalesce(outflow, 0), 2))
              order by case activity when 'operating' then 1 when 'investing' then 2 else 3 end, account) from g), '[]'::jsonb),
    'by_account', coalesce((select jsonb_agg(jsonb_build_object('account', account, 'name', account_name, 'opening', round(opening, 2), 'closing', round(closing, 2)) order by account)
              from (select account, account_name, coalesce(sum(debit - credit) filter (where day < p_from), 0) opening,
                           coalesce(sum(debit - credit) filter (where day <= p_to), 0) closing
                      from gl where is_cash group by account, account_name) x), '[]'::jsonb),
    'totals', (select jsonb_build_object('opening', round(opening, 2), 'closing', round(closing, 2),
              'operating', coalesce((select round(sum(amount), 2) from alloc where activity = 'operating'), 0),
              'investing', coalesce((select round(sum(amount), 2) from alloc where activity = 'investing'), 0),
              'financing', coalesce((select round(sum(amount), 2) from alloc where activity = 'financing'), 0),
              'net', round(closing - opening, 2)) from bal))
    || public.report_gl_health(p_branch)
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_cashier_variance(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('cashier_variance');
  perform public.report_check_period(p_from, p_to);
  with s as (
    select sh.cashier_id, a.name cashier, sh.expected, sh.counted, sh.difference, sh.status
      from clinic_reception.shifts sh
      join public.report_workspaces(p_branch) ws on ws.workspace_id = sh.workspace_id
      left join public.admins a on a.id = sh.cashier_id
     where (sh.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to),
  g as (
    select cashier_id, cashier, count(*) shifts, count(*) filter (where status = 'open') open_shifts,
           coalesce(sum(expected), 0) expected, coalesce(sum(counted), 0) counted,
           coalesce(sum(difference) filter (where difference < 0), 0) short_total,
           coalesce(sum(difference) filter (where difference > 0), 0) over_total,
           coalesce(sum(difference), 0) net_difference,
           count(*) filter (where difference < 0) short_count, count(*) filter (where difference > 0) over_count,
           coalesce(min(difference), 0) worst_short
      from s group by cashier_id, cashier)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(g) - 'cashier_id' order by net_difference, cashier) from g), '[]'::jsonb),
    'totals', (select jsonb_build_object('shifts', coalesce(sum(shifts), 0), 'expected', coalesce(sum(expected), 0), 'counted', coalesce(sum(counted), 0),
              'short_total', coalesce(sum(short_total), 0), 'over_total', coalesce(sum(over_total), 0), 'net_difference', coalesce(sum(net_difference), 0),
              'short_count', coalesce(sum(short_count), 0)) from g))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_catalog()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select case when public.my_admin_id() is null then '[]'::jsonb else jsonb_build_object(
    'reports', coalesce((select jsonb_agg(jsonb_build_object('code', g.code, 'title', g.title, 'area', g.area, 'sensitive', g.sensitive,
                                                            'allowed', public.report_allowed(g.code)) order by g.sort)
                          from public.report_registry g where g.active), '[]'::jsonb),
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.created_at)
                           from public.inventory_branches b where b.active), '[]'::jsonb),
    'is_owner', public.is_super()) end
$function$
;
CREATE OR REPLACE FUNCTION public.report_check_period(p_from date, p_to date)
 RETURNS void
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
begin
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from > 366 then raise exception 'راجع الفترة'; end if;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_claim_adjustments(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('claim_adjustments');
  perform public.report_check_period(p_from, p_to);
  with x as (
    select (r.created_at at time zone 'Africa/Cairo')::date as day, c.entity, r.kind, r.amount, r.reason, r.status,
           ad.name requested_by, rv.name reviewed_by, c.amount claim_amount
      from clinic_reception.requests r
      join public.report_claims(p_branch) c on c.claim_id = r.subject_id and c.workspace_id = r.workspace_id
      left join public.admins ad on ad.id = r.created_by
      left join public.admins rv on rv.id = r.reviewed_by
     where r.kind in ('claim_correction', 'claim_contractual', 'claim_loss', 'claim_payment', 'claim_submit')
       and (r.created_at at time zone 'Africa/Cairo')::date between p_from and p_to)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(x) order by day desc, entity) from x), '[]'::jsonb),
    'by_kind', coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'count', n, 'amount', a) order by kind)
                           from (select kind, count(*) n, sum(amount) a from x where status <> 'rejected' group by kind) k), '[]'::jsonb),
    'totals', (select jsonb_build_object('count', count(*),
              'returned', count(*) filter (where kind = 'claim_correction'),
              'contractual', coalesce(sum(amount) filter (where kind = 'claim_contractual' and status = 'approved'), 0),
              'loss', coalesce(sum(amount) filter (where kind = 'claim_loss' and status = 'approved'), 0),
              'collected', coalesce(sum(amount) filter (where kind = 'claim_payment' and status = 'approved'), 0),
              'pending', count(*) filter (where status = 'pending')) from x))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_claims_monthly(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('claims_monthly');
  perform public.report_check_period(p_from, p_to);
  with c as (select * from public.report_claims(p_branch) where day between p_from and p_to),
  g as (
    select entity_id, entity, entity_kind, count(*) claims,
           count(*) filter (where status = 'ready') ready, count(*) filter (where status = 'submitted') submitted,
           count(*) filter (where status = 'correction') correction, count(*) filter (where status = 'settled') settled,
           sum(amount) amount, sum(paid) paid, sum(contractual) contractual, sum(allowance) allowance, sum(outstanding) outstanding
      from c group by entity_id, entity, entity_kind)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(g) - 'entity_id' order by amount desc, entity) from g), '[]'::jsonb),
    'totals', (select jsonb_build_object('claims', coalesce(sum(claims), 0), 'amount', coalesce(sum(amount), 0), 'paid', coalesce(sum(paid), 0),
              'contractual', coalesce(sum(contractual), 0), 'allowance', coalesce(sum(allowance), 0), 'outstanding', coalesce(sum(outstanding), 0),
              'ready', coalesce(sum(ready), 0), 'submitted', coalesce(sum(submitted), 0), 'correction', coalesce(sum(correction), 0),
              'settled', coalesce(sum(settled), 0)) from g))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_daily_flash(p_day date DEFAULT NULL::date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare d date := coalesce(p_day, (now() at time zone 'Africa/Cairo')::date - 1); v jsonb;
begin
  perform public.report_require('daily_flash');
  with o as (select * from public.report_orders(d - 6, d, p_branch)),
  ap as (select a.* from clinic_reception.appointments a join public.report_workspaces(p_branch) w on w.workspace_id = a.workspace_id
          where (a.starts_at at time zone 'Africa/Cairo')::date = d and coalesce(a.source, '') <> 'sandbox' and not clinic_finance.is_test('patient', a.patient_id::text))
  select jsonb_build_object(
    'day', d,
    'revenue', (select coalesce(sum(net), 0) from o where day = d),
    'revenue_week', coalesce((select jsonb_agg(jsonb_build_object('day', g.day, 'net', coalesce((select sum(net) from o where o.day = g.day), 0)) order by g.day)
                                from (select gs::date as day from generate_series(d - 6, d, interval '1 day') gs) g), '[]'::jsonb),
    'collections', (select coalesce(sum(p.amount), 0) from clinic_reception.payments p join public.report_workspaces(p_branch) w on w.workspace_id = p.workspace_id
                     where (p.created_at at time zone 'Africa/Cairo')::date = d),
    'visits', (select count(*) from clinic_reception.visits vi join public.report_workspaces(p_branch) w on w.workspace_id = vi.workspace_id
                where (vi.opened_at at time zone 'Africa/Cairo')::date = d and not clinic_finance.is_test('patient', vi.patient_id::text)),
    'appointments', (select count(*) from ap),
    'no_show', (select count(*) from ap where status = 'no_show'),
    'cancelled', (select count(*) from ap where status = 'cancelled'),
    'leads_new', (select count(*) from public.leads l where (l.received_at at time zone 'Africa/Cairo')::date = d and (p_branch is null or l.branch_id = p_branch)),
    'leads_booked', (select count(*) from clinic_reception.attributions t join clinic_reception.appointments a on a.id = t.appointment_id
                       join public.report_workspaces(p_branch) w on w.workspace_id = a.workspace_id
                      where t.lead_id is not null and clinic_reception.lead_sourced(a.id) and coalesce(a.source, '') <> 'sandbox' and (a.created_at at time zone 'Africa/Cairo')::date = d),
    'low_stock', (select count(*) from public.inventory_alerts where alert_type = 'low_stock' and resolved_at is null),
    'unbilled', (select jsonb_build_object('count', count(*), 'value', coalesce(sum(net), 0)) from public.report_orders(d - 29, d, p_branch) where not invoiced and not package_covered),
    'cash_difference', (select coalesce(sum(sh.difference), 0) from clinic_reception.shifts sh join public.report_workspaces(p_branch) w on w.workspace_id = sh.workspace_id
                         where (sh.opened_at at time zone 'Africa/Cairo')::date = d))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_deferred_revenue(p_as_of date DEFAULT NULL::date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare d date := coalesce(p_as_of, (now() at time zone 'Africa/Cairo')::date); v jsonb;
begin
  perform public.report_require('deferred_revenue');
  with p as (
    select ws.branch_name branch, pt.file_no patient_file, k.name package, (k.purchased_at at time zone 'Africa/Cairo')::date purchased,
           k.expires_on, k.status, k.contract_price, k.funded, k.recognized,
           coalesce(sum(e.quantity), 0) sessions_total, coalesce(sum(e.used), 0) sessions_used,
           round(coalesce(sum(e.allocated_value - e.recognized), 0), 2) remaining_value
      from clinic_reception.packages k
      join public.report_workspaces(p_branch) ws on ws.workspace_id = k.workspace_id
      join clinic_reception.patients pt on pt.id = k.patient_id
      left join clinic_reception.entitlements e on e.package_id = k.id
     where k.status in ('active', 'frozen') and (k.purchased_at at time zone 'Africa/Cairo')::date <= d
     group by ws.branch_name, pt.file_no, k.id)
  select jsonb_build_object(
    'as_of', d,
    'rows', coalesce((select jsonb_agg(to_jsonb(p) || jsonb_build_object('sessions_left', sessions_total - sessions_used,
              'days_to_expiry', expires_on - d) order by expires_on, patient_file) from p), '[]'::jsonb),
    'totals', (select jsonb_build_object('packages', count(*), 'contract', coalesce(sum(contract_price), 0), 'funded', coalesce(sum(funded), 0),
              'recognized', coalesce(sum(recognized), 0), 'remaining_value', coalesce(sum(remaining_value), 0),
              'sessions_left', coalesce(sum(sessions_total - sessions_used), 0),
              'expiring_30', count(*) filter (where expires_on - d between 0 and 30)) from p))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_device_roi(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; days integer := p_to - p_from + 1;
begin
  perform public.report_require('device_roi');
  perform public.report_check_period(p_from, p_to);
  with oc as (select * from public.report_order_costs(p_from, p_to, p_branch)),
  u as (
    select d.id device_id, d.code, d.name, d.meter_kind, d.asset_key, count(du.id) uses, coalesce(sum(du.minutes), 0) minutes,
           coalesce(sum(du.meter_after - du.meter_before), 0) meter,
           coalesce(sum(oc.net), 0) revenue, coalesce(sum(oc.contractual + oc.doctor_fee + oc.referral_fee + oc.supplies), 0) direct_costs
      from clinic_reception.devices d
      join public.report_workspaces(p_branch) w on w.workspace_id = d.workspace_id
      left join clinic_reception.device_uses du on du.device_id = d.id
      left join oc on oc.order_id = du.order_id
     where du.id is null or oc.order_id is not null
     group by d.id, d.code, d.name, d.meter_kind, d.asset_key)
  select jsonb_build_object('days', days,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('code', code, 'device', name, 'meter_kind', meter_kind, 'uses', uses, 'hours', round(minutes / 60.0, 1),
              'meter', round(meter, 2), 'uses_per_day', round(uses::numeric / days, 2), 'revenue', round(revenue, 2), 'direct_costs', round(direct_costs, 2),
              'contribution', round(revenue - direct_costs, 2), 'asset_linked', asset_key is not null and btrim(asset_key) <> '') order by revenue - direct_costs desc, name) from u), '[]'::jsonb),
    'totals', (select jsonb_build_object('devices', count(*), 'uses', coalesce(sum(uses), 0), 'hours', round(coalesce(sum(minutes), 0) / 60.0, 1),
              'revenue', round(coalesce(sum(revenue), 0), 2), 'direct_costs', round(coalesce(sum(direct_costs), 0), 2), 'contribution', round(coalesce(sum(revenue - direct_costs), 0), 2),
              'idle_devices', count(*) filter (where uses = 0)) from u))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_discounts_by_employee(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('discounts_by_employee');
  perform public.report_check_period_long(p_from, p_to);
  with l as (select * from public.report_case_lines_f(p_from, p_to, p_branch, coalesce(p_filters, '{}'::jsonb))),
  g as (select employee_id, coalesce(max(employee_name), '—') employee, count(distinct visit_id) filter (where discount > 0) cases_discounted,
               count(*) filter (where discount > 0) lines_discounted, count(distinct visit_id) cases, sum(discount) discount, sum(gross) gross
          from l group by employee_id)
  select jsonb_build_object(
    'threshold', 8,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('employee_id', employee_id, 'employee', employee, 'cases', cases, 'cases_discounted', cases_discounted,
              'lines_discounted', lines_discounted, 'discount', discount, 'gross', gross,
              'pct', case when gross > 0 then round(discount * 100 / gross, 1) end) order by discount desc, employee) from g), '[]'::jsonb),
    'totals', (select jsonb_build_object('cases', count(distinct visit_id), 'cases_discounted', count(distinct visit_id) filter (where discount > 0),
              'discount', coalesce(sum(discount), 0), 'gross', coalesce(sum(gross), 0),
              'pct', case when sum(gross) > 0 then round(sum(discount) * 100 / sum(gross), 1) end) from l),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_doctor_day(p_day date DEFAULT NULL::date, p_doctor_key text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_today date := clinic_reception.business_day(now());
  v_preview boolean := public.is_super() or public.has_role('general_manager');
  v_keys text[];
  v_day date;
  v jsonb;
begin
  perform public.report_require('doctor_day');
  if v_preview and nullif(btrim(p_doctor_key), '') is not null then
    v_keys := array[btrim(p_doctor_key)];
    v_day := coalesce(p_day, v_today);
  else
    select coalesce(array_agg(k.k), '{}') into v_keys from public.report_my_doctor_keys() k(k);
    v_day := case when v_preview then coalesce(p_day, v_today) else v_today end;   -- a doctor always sees today only
  end if;

  with ap as (
    select a.id, a.starts_at, a.status, a.arrived_at, pt.name patient, pt.file_no, s.name service, pr.name doctor,
           vs.opened_at, vs.closed_at, vs.status visit_status
      from clinic_reception.appointments a
      join public.report_workspaces(null) w on w.workspace_id = a.workspace_id
      join clinic_reception.providers pr on pr.id = a.provider_id
      join clinic_reception.patients pt on pt.id = a.patient_id
      join clinic_reception.services s on s.id = a.service_id
      left join clinic_reception.visits vs on vs.appointment_id = a.id
     where pr.doctor_key = any(v_keys)
       and a.starts_at >= public.staff_bd_lo(v_day) and a.starts_at < public.staff_bd_lo(v_day + 1)
       and a.status <> 'cancelled' and coalesce(a.source, '') <> 'sandbox'),
  x as (
    select ap.*, case
             when ap.status = 'no_show' then 'no_show'
             when ap.visit_status = 'completed' or ap.status = 'completed' then 'done'
             when ap.opened_at is not null then 'in_visit'
             when ap.status = 'arrived' then 'waiting'
             else 'booked' end state
      from ap)
  select jsonb_build_object(
    'day', v_day,
    'mode', case when v_preview then 'preview' else 'doctor' end,
    'linked', coalesce(array_length(v_keys, 1), 0) > 0,
    'rows', coalesce((select jsonb_agg(jsonb_build_object(
              'time', to_char(x.starts_at at time zone 'Africa/Cairo', 'HH24:MI'), 'patient', x.patient, 'file_no', x.file_no,
              'service', x.service, 'doctor', x.doctor, 'state', x.state,
              'arrived', to_char(x.arrived_at at time zone 'Africa/Cairo', 'HH24:MI'),
              'wait_min', case when x.arrived_at is not null then round(extract(epoch from coalesce(x.opened_at, now()) - x.arrived_at) / 60)::int end)
              order by x.starts_at) from x), '[]'::jsonb),
    'totals', (select jsonb_build_object('patients', count(*), 'waiting', count(*) filter (where x.state = 'waiting'),
              'in_visit', count(*) filter (where x.state = 'in_visit'), 'done', count(*) filter (where x.state = 'done'),
              'booked', count(*) filter (where x.state = 'booked'), 'no_show', count(*) filter (where x.state = 'no_show')) from x),
    'options', case when v_preview then jsonb_build_object('doctors', coalesce((
              select jsonb_agg(jsonb_build_object('key', d.doctor_key, 'name', d.name) order by d.name)
                from (select distinct on (pr.doctor_key) pr.doctor_key, pr.name from clinic_reception.providers pr
                        join public.report_workspaces(null) w on w.workspace_id = pr.workspace_id
                       where pr.active and nullif(btrim(pr.doctor_key), '') is not null order by pr.doctor_key, pr.name) d), '[]'::jsonb))
              else '{}'::jsonb end)
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_doctor_dues(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_provider uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; v_rows jsonb;
begin
  v := public.report_doctor_dues_before_balances(p_from, p_to, p_branch, p_provider);
  perform clinic_finance.doctor_report_branches(p_branch);   -- 20261210140000: a branch the person can't see is refused
  with r as (
    select e.rw, e.ord, nullif(e.rw->>'doctor_key', '') dk, (e.rw->>'balance')::numeric bal,
           coalesce((e.rw->>'accrued')::numeric, 0) - coalesce((e.rw->>'adjustments')::numeric, 0) - coalesce((e.rw->>'paid')::numeric, 0) movement
      from jsonb_array_elements(coalesce(v->'rows', '[]'::jsonb)) with ordinality e(rw, ord)),
  c as (
    select r.*, case when r.dk is null or r.bal is null then null else round(r.bal
             - coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j
                           join clinic_reception.journal_lines l on l.entry_id = j.id and l.account in ('2120', '1194')
                           join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live' and (clinic_finance.doctor_report_branches(p_branch) is null or coalesce(w.branch_id, public.default_branch_id()) = any(clinic_finance.doctor_report_branches(p_branch)))
                           join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id
                          where p.doctor_key = r.dk and j.business_date > p_to), 0)
             + coalesce((select sum(q.gross) from clinic_finance.doctor_payouts q
                          where q.doctor_key = r.dk and q.status = 'approved' and (q.created_at at time zone 'Africa/Cairo')::date > p_to and (clinic_finance.doctor_report_branches(p_branch) is null or q.branch_id = any(clinic_finance.doctor_report_branches(p_branch)))), 0), 2) end closing
      from r)
  select coalesce(jsonb_agg(c.rw || jsonb_build_object('closing_balance', c.closing, 'opening_balance', round(c.closing - c.movement, 2)) order by c.ord), '[]'::jsonb)
    into v_rows from c;
  return v || jsonb_build_object('rows', v_rows,
    'totals', coalesce(v->'totals', '{}'::jsonb) || jsonb_build_object(
      'opening_balance', coalesce((select sum((x->>'opening_balance')::numeric) from jsonb_array_elements(v_rows) x), 0),
      'closing_balance', coalesce((select sum((x->>'closing_balance')::numeric) from jsonb_array_elements(v_rows) x), 0)));
end $function$
;
CREATE OR REPLACE FUNCTION public.report_entity_profitability(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('entity_profitability');
  perform public.report_check_period(p_from, p_to);
  with o as (
    select c.entity, c.entity_kind, ro.order_id, ro.visit_id, ro.net, c.amount claim_amount, c.contractual, c.paid,
           coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j
                       join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                      where j.workspace_id = c.workspace_id and j.source = 'doctor_fee' and j.source_id = ro.order_id), 0) doctor_fee,
           coalesce(od.cost, 0) supplies_cost, v.patient_id
      from public.report_orders(p_from, p_to, p_branch) ro
      join public.report_claims(p_branch) c on c.order_id = ro.order_id
      join clinic_reception.orders od on od.id = ro.order_id
      join clinic_reception.visits v on v.id = ro.visit_id),
  g as (
    select entity, entity_kind, count(distinct patient_id) patients, count(distinct visit_id) visits, count(*) services,
           sum(net) revenue, sum(claim_amount) claimed, sum(contractual) contractual, sum(paid) collected,
           sum(doctor_fee) doctor_fees, sum(supplies_cost) supplies_cost,
           sum(net - contractual - doctor_fee - supplies_cost) margin
      from o group by entity, entity_kind)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(g) || jsonb_build_object('margin_pct', case when revenue > 0 then round(100 * margin / revenue, 1) end)
              order by revenue desc, entity) from g), '[]'::jsonb),
    'totals', (select jsonb_build_object('patients', coalesce(sum(patients), 0), 'visits', coalesce(sum(visits), 0), 'services', coalesce(sum(services), 0),
              'revenue', coalesce(sum(revenue), 0), 'claimed', coalesce(sum(claimed), 0), 'contractual', coalesce(sum(contractual), 0),
              'collected', coalesce(sum(collected), 0), 'doctor_fees', coalesce(sum(doctor_fees), 0), 'supplies_cost', coalesce(sum(supplies_cost), 0),
              'margin', coalesce(sum(margin), 0),
              'margin_pct', case when sum(revenue) > 0 then round(100 * sum(margin) / sum(revenue), 1) end) from g))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_fixed_assets(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('fixed_assets');
  perform public.report_check_period(p_from, p_to);
  with gl as (select * from public.report_gl(null) where account like '12%' or account = '5221'),
  g as (
    select account, account_name,
           coalesce(sum(debit - credit) filter (where day < p_from), 0) opening,
           coalesce(sum(debit) filter (where day between p_from and p_to), 0) additions,
           coalesce(sum(credit) filter (where day between p_from and p_to), 0) reductions,
           coalesce(sum(debit - credit) filter (where day <= p_to), 0) closing
      from gl where account like '12%' group by account, account_name)
  select jsonb_build_object(
    'scope', 'company',
    'rows', coalesce((select jsonb_agg(jsonb_build_object('account', account, 'name', account_name, 'opening', round(opening, 2), 'additions', round(additions, 2),
              'reductions', round(reductions, 2), 'closing', round(closing, 2)) order by account) from g where opening <> 0 or additions <> 0 or reductions <> 0), '[]'::jsonb),
    'totals', jsonb_build_object(
              'cost', coalesce((select sum(closing) from g where account not like '129%'), 0),
              'accumulated', coalesce((select -sum(closing) from g where account like '129%'), 0),
              'net_book_value', coalesce((select sum(closing) from g), 0),
              'additions', coalesce((select sum(additions) from g where account not like '129%'), 0),
              'depreciation', coalesce((select sum(debit - credit) from gl where account = '5221' and day between p_from and p_to), 0)))
    || public.report_gl_health(null)
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_gl(p_branch uuid)
 RETURNS TABLE(entry_id uuid, day date, account text, account_name text, kind text, parent_code text, parent_name text, debit numeric, credit numeric, in_branch boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  with eb as (
    select e.id, e.business_date, coalesce(e.branch_id, w.branch_id) as branch_id
      from clinic_finance.entries e
      left join clinic_reception.journal j on e.source like 'reception\_%' and j.id = e.source_id and j.finance_entry_id = e.id
      left join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live')
  select l.entry_id, eb.business_date, l.account, a.name, a.kind, cfg.parent_code, pa.name, l.debit, l.credit,
         (p_branch is null or coalesce(eb.branch_id = p_branch, false)) and (public.my_admin_id() is null or public.sees_all_branches() or coalesce(eb.branch_id = any(public.my_branch_ids()), false))
    from clinic_finance.lines l
    join eb on eb.id = l.entry_id
    join clinic_finance.accounts a on a.code = l.account
    left join clinic_finance.account_config cfg on cfg.code = l.account
    left join clinic_finance.accounts pa on pa.code = cfg.parent_code
$function$
;
CREATE OR REPLACE FUNCTION public.report_gl_health(p_branch uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select jsonb_build_object(
    'unposted', (select count(*) from clinic_reception.journal j join public.report_workspaces(p_branch) w on w.workspace_id = j.workspace_id
                  where j.finance_entry_id is null),
    'branch_scope', case when p_branch is null then 'all' else 'branch' end)
$function$
;
CREATE OR REPLACE FUNCTION public.report_gna_expenses(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; prev_from date := p_from - (p_to - p_from + 1); prev_to date := p_from - 1;
begin
  perform public.report_require('gna_expenses');
  perform public.report_check_period(p_from, p_to);
  with g as (
    select account, account_name, parent_name,
           coalesce(sum(debit - credit) filter (where day between p_from and p_to), 0) cur,
           coalesce(sum(debit - credit) filter (where day between prev_from and prev_to), 0) prev
      from public.report_gl(p_branch)
     where kind = 'expense' and public.report_section(account, kind) in ('gna', 'other_expense') and in_branch and day between prev_from and p_to
     group by account, account_name, parent_name),
  tot as (select sum(cur) c from g)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(jsonb_build_object('group', parent_name, 'account', account, 'name', account_name, 'current', round(cur, 2),
              'previous', round(prev, 2), 'change', round(cur - prev, 2),
              'share', case when (select c from tot) > 0 then round(100 * cur / (select c from tot), 1) end) order by cur desc, account)
              from g where cur <> 0 or prev <> 0), '[]'::jsonb),
    'totals', (select jsonb_build_object('current', coalesce(sum(cur), 0), 'previous', coalesce(sum(prev), 0), 'change', coalesce(sum(cur - prev), 0)) from g))
    || public.report_gl_health(p_branch)
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_lead_response(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('lead_response');
  perform public.report_check_period(p_from, p_to);
  with l as (
    select l.id, l.source, l.assigned_to, l.current_status, l.received_at,
           (select min(la.attempt_date) from public.lead_attempts la where la.lead_id = l.id) first_at
      from public.leads l where (l.received_at at time zone 'Africa/Cairo')::date between p_from and p_to and (p_branch is null or l.branch_id = p_branch)),
  x as (select l.*, extract(epoch from l.first_at - l.received_at) / 60 mins from l),
  g as (
    select coalesce(ad.name, 'مش متوزع') employee, count(*) leads, count(x.first_at) contacted, count(*) filter (where x.first_at is null) untouched,
           round(avg(x.mins)::numeric, 1) avg_first_response, round((percentile_cont(0.5) within group (order by x.mins))::numeric, 1) median_first_response,
           count(*) filter (where x.mins <= 15) within_15,
           count(*) filter (where public.lead_counts_booked(x.id)) booked
      from x left join public.admins ad on ad.id = x.assigned_to group by ad.name)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(g) || jsonb_build_object('conversion', case when leads > 0 then round(100.0 * booked / leads, 1) end)
              order by leads desc, employee) from g), '[]'::jsonb),
    'by_source', coalesce((select jsonb_agg(jsonb_build_object('source', source, 'leads', n, 'booked', b) order by n desc)
              from (select source, count(*) n, count(*) filter (where public.lead_counts_booked(id)) b from x group by source) s), '[]'::jsonb),
    'totals', (select jsonb_build_object('leads', count(*), 'contacted', count(first_at), 'untouched', count(*) filter (where first_at is null),
              'avg_first_response', round(avg(mins)::numeric, 1), 'within_15', count(*) filter (where mins <= 15),
              'booked', count(*) filter (where public.lead_counts_booked(id))) from x))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_locations(p_branch uuid)
 RETURNS TABLE(location_id uuid, location text, location_kind text, branch_name text, is_pharmacy boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select l.id, l.name, l.kind, coalesce(b.name, 'المخزن المركزي'), (l.name ~ '(ادوية|أدوية|دواء|صيدلية)')
    from public.inventory_locations l left join public.inventory_branches b on b.id = l.branch_id
   where p_branch is null or l.branch_id = p_branch
$function$
;
CREATE OR REPLACE FUNCTION public.report_lost_followups(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; f_spec text := nullif(p_filters->>'specialty', ''); f_doc uuid := public.report_filter_uuid(p_filters, 'provider_id');
        f_end date := least(p_to, clinic_reception.business_day(now()) - 1);
begin
  perform public.report_require('lost_followups');
  perform public.report_check_period_long(p_from, p_to);
  with f as (
    select fu.id, fu.status, fu.due_date, fu.attempts, pt.id patient_id, pt.file_no, pr.name doctor, pr.department specialty
      from clinic_reception.follow_ups fu
      join public.report_workspaces(p_branch) w on w.workspace_id = fu.workspace_id
      join clinic_reception.patients pt on pt.id = fu.patient_id
      join clinic_reception.providers pr on pr.id = fu.provider_id
     where fu.due_date between p_from and f_end and fu.status <> 'closed'
       and not clinic_finance.is_test('patient', pt.id::text)
       and (f_spec is null or pr.department = f_spec) and (f_doc is null or pr.id = f_doc)),
  m as (
    select f.*, (select max(clinic_reception.business_day(v.opened_at)) from clinic_reception.visits v where v.patient_id = f.patient_id) last_visit
      from f
     where f.status = 'open'
       and not exists (select 1 from clinic_reception.visits v where v.patient_id = f.patient_id and clinic_reception.business_day(v.opened_at) >= f.due_date))
  select jsonb_build_object(
    'until', f_end,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('patient_file', file_no, 'doctor', doctor, 'specialty', specialty, 'due_date', due_date,
              'last_visit', last_visit, 'attempts', attempts, 'days_late', f_end - due_date + 1) order by due_date, file_no) from (select * from m order by due_date limit 2000) z), '[]'::jsonb),
    'totals', jsonb_build_object('missed', (select count(*) from m), 'due', (select count(*) from f),
              'pct', case when (select count(*) from f) > 0 then round((select count(*) from m) * 100.0 / (select count(*) from f), 1) end),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_medicines_consumption(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
      declare r jsonb := clinic_reception.report_medicines_consumption_full(p_from, p_to, p_branch); see boolean := clinic_reception.can_see_cost();
      begin
        if not see then r := clinic_reception.strip_cost(r, array['cost', 'included_cost', 'loss_cost', 'sold_cost', 'margin', 'variance_value']); end if;
        return case when jsonb_typeof(r) = 'object' then r || jsonb_build_object('can_see_cost', see) else r end;
      end $function$
;
CREATE OR REPLACE FUNCTION public.report_metric_meta(p_metric text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select case when public.staff_money_dept(p_metric) is not null and b is not null
                   and (select money_basis from public.staff_commitment_settings where id) = 'net'
              then b || jsonb_build_object('label', 'صافي الربح بعد المصاريف — ' || (b->>'label'), 'net', true)
              else b end
    from (select public.report_metric_meta_before_net(p_metric) b) x
$function$
;
CREATE OR REPLACE FUNCTION public.report_no_show_by_doctor(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('no_show_by_doctor');
  perform public.report_check_period(p_from, p_to);
  with a as (
    select ap.provider_id, pr.name doctor, pr.department specialty, ap.status, nullif(btrim(ap.cancel_reason), '') reason
      from clinic_reception.appointments ap
      join public.report_workspaces(p_branch) ws on ws.workspace_id = ap.workspace_id
      join clinic_reception.providers pr on pr.id = ap.provider_id
     where (ap.starts_at at time zone 'Africa/Cairo')::date between p_from and p_to and coalesce(ap.source, '') <> 'sandbox'),
  g as (
    select provider_id, doctor, specialty, count(*) booked,
           count(*) filter (where status in ('arrived', 'completed')) attended,
           count(*) filter (where status = 'no_show') no_show,
           count(*) filter (where status = 'cancelled') cancelled
      from a group by provider_id, doctor, specialty)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(jsonb_build_object('doctor', doctor, 'specialty', specialty, 'booked', booked, 'attended', attended,
              'no_show', no_show, 'cancelled', cancelled,
              'no_show_rate', case when booked > 0 then round(100.0 * no_show / booked, 1) else 0 end,
              'cancel_rate', case when booked > 0 then round(100.0 * cancelled / booked, 1) else 0 end) order by no_show + cancelled desc, doctor) from g), '[]'::jsonb),
    'reasons', coalesce((select jsonb_agg(jsonb_build_object('reason', reason, 'count', n) order by n desc)
                           from (select reason, count(*) n from a where status = 'cancelled' and reason is not null group by reason order by n desc limit 10) r), '[]'::jsonb),
    'totals', (select jsonb_build_object('booked', coalesce(sum(booked), 0), 'attended', coalesce(sum(attended), 0), 'no_show', coalesce(sum(no_show), 0),
              'cancelled', coalesce(sum(cancelled), 0)) from g))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_nursing_variance(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
      declare r jsonb := clinic_reception.report_nursing_variance_full(p_from, p_to, p_branch); see boolean := clinic_reception.can_see_cost();
      begin
        if not see then r := clinic_reception.strip_cost(r, array['cost', 'included_cost', 'loss_cost', 'sold_cost', 'margin', 'variance_value']); end if;
        return case when jsonb_typeof(r) = 'object' then r || jsonb_build_object('can_see_cost', see) else r end;
      end $function$
;
CREATE OR REPLACE FUNCTION public.report_patient_balances(p_as_of date DEFAULT NULL::date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare d date := coalesce(p_as_of, (now() at time zone 'Africa/Cairo')::date); v jsonb;
begin
  perform public.report_require('patient_balances');
  with mv as (
    select ws.branch_name, nullif(j.dimensions->>'patient_id', '')::uuid patient_id, l.account, l.debit, l.credit, j.created_at
      from clinic_reception.journal j
      join clinic_reception.journal_lines l on l.entry_id = j.id and l.account in ('2150', '1122')
      join public.report_workspaces(p_branch) ws on ws.workspace_id = j.workspace_id
     where (j.created_at at time zone 'Africa/Cairo')::date <= d and j.dimensions ? 'patient_id'),
  g as (
    select mv.patient_id, max(mv.branch_name) branch, pt.file_no patient_file,
           round(coalesce(sum(mv.credit - mv.debit) filter (where mv.account = '2150'), 0), 2) credit_held,
           round(coalesce(sum(mv.debit - mv.credit) filter (where mv.account = '1122'), 0), 2) receivable,
           (max(mv.created_at) at time zone 'Africa/Cairo')::date last_movement
      from mv left join clinic_reception.patients pt on pt.id = mv.patient_id
     group by mv.patient_id, pt.file_no),
  f as (select * from g where credit_held <> 0 or receivable <> 0)
  select jsonb_build_object(
    'as_of', d,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('branch', branch, 'patient_file', patient_file, 'credit_held', credit_held,
              'receivable', receivable, 'last_movement', last_movement, 'age_days', d - last_movement)
              order by greatest(credit_held, receivable) desc) from f), '[]'::jsonb),
    'totals', (select jsonb_build_object('patients', count(*), 'credit_held', coalesce(sum(credit_held), 0), 'receivable', coalesce(sum(receivable), 0)) from f))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_patient_sources(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('patient_sources');
  perform public.report_check_period(p_from, p_to);
  with a as (
    select a.id, coalesce(nullif(t.source, ''), nullif(a.source, ''), 'unknown') source, a.status, a.patient_id,
           (select coalesce(sum(round(o.price * o.quantity * (1 - o.discount / 100), 2)), 0) from clinic_reception.visits vs
              join clinic_reception.orders o on o.visit_id = vs.id and o.status = 'completed' where vs.appointment_id = a.id) revenue
      from clinic_reception.appointments a join public.report_workspaces(p_branch) w on w.workspace_id = a.workspace_id
      left join clinic_reception.attributions t on t.appointment_id = a.id
     where (a.starts_at at time zone 'Africa/Cairo')::date between p_from and p_to and coalesce(a.source, '') <> 'sandbox'),
  g as (select source, count(*) appointments, count(distinct patient_id) patients, count(*) filter (where status in ('arrived', 'completed')) attended,
               count(*) filter (where status = 'no_show') no_show, sum(revenue) revenue from a group by source),
  tot as (select sum(appointments) n, sum(revenue) rv from g)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(g) || jsonb_build_object('share', case when (select n from tot) > 0 then round(100.0 * appointments / (select n from tot), 1) end,
              'attendance_rate', case when appointments > 0 then round(100.0 * attended / appointments, 1) end) order by appointments desc) from g), '[]'::jsonb),
    'totals', (select jsonb_build_object('appointments', coalesce(sum(appointments), 0), 'patients', coalesce(sum(patients), 0), 'attended', coalesce(sum(attended), 0),
              'revenue', coalesce(sum(revenue), 0), 'unknown', coalesce(sum(appointments) filter (where source = 'unknown'), 0)) from g))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_peak_hours(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('peak_hours');
  perform public.report_check_period_long(p_from, p_to);
  with c as (
    select distinct x.visit_id, (x.opened_at at time zone 'Africa/Cairo') t from public.report_case_lines_f(p_from, p_to, p_branch, coalesce(p_filters, '{}'::jsonb)) x),
  -- how many of each weekday the period has (0 = Sunday … 6 = Saturday), to turn counts into an average per hour
  w as (select extract(dow from d)::int dow, count(*) n from generate_series(p_from, p_to, interval '1 day') d group by 1),
  g as (select extract(dow from t)::int dow, extract(hour from t)::int hr, count(*) cases from c group by 1, 2),
  a as (select g.*, round(g.cases::numeric / greatest(coalesce(w.n, 1), 1), 1) avg from g left join w on w.dow = g.dow)
  select jsonb_build_object(
    'cells', coalesce((select jsonb_agg(jsonb_build_object('dow', dow, 'hour', hr, 'cases', cases, 'avg', avg) order by dow, hr) from a), '[]'::jsonb),
    'peak', (select jsonb_build_object('dow', dow, 'hour', hr, 'cases', cases, 'avg', avg) from a order by avg desc, cases desc, dow, hr limit 1),
    'totals', jsonb_build_object('cases', (select count(*) from c), 'days', p_to - p_from + 1),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_referral_efficiency(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('referral_efficiency');
  perform public.report_check_period(p_from, p_to);
  with r as (
    select x.referring_doctor_key ref_key, o.id order_id, o.status, s.department specialty, v.patient_id,
           round(o.price * o.quantity * (1 - o.discount / 100), 2) net, (x.referring_doctor_key = pr.doctor_key or x.referring_doctor_key = x.performing_doctor_key) self_ref
      from clinic_reception.order_ext x
      join clinic_reception.orders o on o.id = x.order_id
      join public.report_workspaces(p_branch) w on w.workspace_id = o.workspace_id
      join clinic_reception.visits v on v.id = o.visit_id
      join clinic_reception.services s on s.id = o.service_id
      join clinic_reception.providers pr on pr.id = o.provider_id
     where nullif(btrim(x.referring_doctor_key), '') is not null and clinic_finance.work_day(v.opened_at, coalesce(o.completed_at, o.created_at)) between p_from and p_to),
  fees as (
    select j.source_id order_id, sum(l.credit - l.debit) fee from clinic_reception.journal j
      join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
     where j.source in ('referral_fee', 'referral_reversal', 'referral_restore') group by j.source_id),
  g as (
    select r.ref_key, coalesce((select max(name) from clinic_reception.providers p where p.doctor_key = r.ref_key), r.ref_key) doctor,
           count(*) referred, count(distinct patient_id) patients, count(*) filter (where status = 'completed') executed,
           count(*) filter (where status = 'cancelled') cancelled, count(*) filter (where self_ref) self_referrals,
           coalesce(sum(net) filter (where status = 'completed'), 0) revenue, coalesce(sum(f.fee), 0) referral_fees,
           string_agg(distinct specialty, '، ') specialties
      from r left join fees f on f.order_id = r.order_id group by r.ref_key)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(g) - 'ref_key' || jsonb_build_object('conversion', case when referred > 0 then round(100.0 * executed / referred, 1) end)
              order by revenue desc, doctor) from g), '[]'::jsonb),
    'open_issues', (select count(*) from clinic_reception.referral_issues ri join public.report_workspaces(p_branch) w on w.workspace_id = ri.workspace_id where ri.resolved_at is null),
    'totals', (select jsonb_build_object('referred', coalesce(sum(referred), 0), 'executed', coalesce(sum(executed), 0), 'cancelled', coalesce(sum(cancelled), 0),
              'revenue', coalesce(sum(revenue), 0), 'referral_fees', coalesce(sum(referral_fees), 0), 'self_referrals', coalesce(sum(self_referrals), 0)) from g))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_revenue_by_doctor(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; f_spec text := nullif(p_filters->>'specialty', ''); f_doc uuid := nullif(p_filters->>'provider_id', '')::uuid; f_payer text := nullif(p_filters->>'payer', '');
begin
  perform public.report_require('revenue_by_doctor');
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from > 366 then raise exception 'راجع الفترة'; end if;
  with o as (
    select * from public.report_orders(p_from, p_to, p_branch) x
     where (f_spec is null or x.specialty = f_spec) and (f_doc is null or x.provider_id = f_doc)
       and (f_payer is null or (f_payer = 'insurance' and x.payer > 0) or (f_payer = 'cash' and x.payer = 0))),
  g as (
    select specialty, provider_id, provider_name, count(distinct visit_id) visits, count(*) services,
           sum(gross) gross, sum(discount) discount, sum(net) net, sum(least(payer, net)) insurance
      from o group by specialty, provider_id, provider_name)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(jsonb_build_object('specialty', specialty, 'provider_id', provider_id, 'doctor', provider_name, 'visits', visits,
              'services', services, 'gross', gross, 'discount', discount, 'net', net, 'insurance', insurance, 'patient', net - insurance)
              order by specialty, net desc) from g), '[]'::jsonb),
    'by_specialty', coalesce((select jsonb_agg(jsonb_build_object('specialty', specialty, 'net', net) order by net desc)
              from (select specialty, sum(net) net from g group by specialty) z), '[]'::jsonb),
    'totals', (select jsonb_build_object('visits', count(distinct visit_id), 'services', count(*), 'gross', coalesce(sum(gross), 0),
              'discount', coalesce(sum(discount), 0), 'net', coalesce(sum(net), 0), 'insurance', coalesce(sum(least(payer, net)), 0)) from o),
    'options', jsonb_build_object(
      'specialties', coalesce((select jsonb_agg(distinct s.department) from clinic_reception.services s join public.report_workspaces(p_branch) w on w.workspace_id = s.workspace_id), '[]'::jsonb),
      'doctors', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name) order by p.name) from clinic_reception.providers p
                             join public.report_workspaces(p_branch) w on w.workspace_id = p.workspace_id where p.active), '[]'::jsonb)))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_section(p_code text, p_kind text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  select case when p_kind = 'income' then 'revenue'
              when p_code like '51%' then 'cost_of_services'
              when p_code like '52%' then 'gna'
              when p_kind = 'expense' then 'other_expense'
              else p_kind end
$function$
;
CREATE OR REPLACE FUNCTION public.report_service_margin(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('service_margin');
  perform public.report_check_period(p_from, p_to);
  with o as (select * from public.report_order_costs(p_from, p_to, p_branch)),
  g as (
    select service, specialty, count(*) orders, round(sum(net), 2) revenue, round(sum(contractual), 2) contractual, round(sum(doctor_fee), 2) doctor_fees,
           round(sum(referral_fee), 2) referral_fees, round(sum(supplies), 2) supplies,
           round(sum(net - contractual - doctor_fee - referral_fee - supplies), 2) margin
      from o group by service, specialty)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(g) || jsonb_build_object('margin_pct', case when revenue > 0 then round(100 * margin / revenue, 1) end,
              'margin_per_order', case when orders > 0 then round(margin / orders, 2) end) order by margin desc, service) from g), '[]'::jsonb),
    'totals', (select jsonb_build_object('orders', coalesce(sum(orders), 0), 'revenue', coalesce(sum(revenue), 0), 'contractual', coalesce(sum(contractual), 0),
              'doctor_fees', coalesce(sum(doctor_fees), 0), 'referral_fees', coalesce(sum(referral_fees), 0), 'supplies', coalesce(sum(supplies), 0),
              'margin', coalesce(sum(margin), 0), 'margin_pct', case when sum(revenue) > 0 then round(100 * sum(margin) / sum(revenue), 1) end,
              'negative_services', count(*) filter (where margin < 0)) from g))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_service_profit(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
-- home_visit_transport wrapper
-- Finance 5 review: period by the VISIT's day (Cairo date of visits.opened_at), keyed like the base rows (services.name + services.department),
-- the total = every approved, non-rejected linked transport (rounded once), and what has no executed service yet = «غير موزّعة».
declare v jsonb := clinic_finance.service_profit_before_transport(p_from, p_to, p_branch); tr jsonb; tot numeric; un numeric;
begin
  with t as (
    select q.id, q.amount, vv.id vid from clinic_finance.requests q
      join clinic_reception.visits vv on vv.id = (q.payload->>'visit_id')::uuid
     where q.kind = 'expense' and q.payload->>'item' = 'home_transport' and q.status = 'approved' and coalesce(q.post_review, '') <> 'rejected'
       and (vv.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to
       and (p_branch is null or exists (select 1 from clinic_reception.workspaces w where w.id = vv.workspace_id and w.branch_id = p_branch))),
  o as (
    select t.id, t.amount / count(*) over (partition by t.id) share, s.name || '|' || coalesce(s.department, '') k
      from t join clinic_reception.orders ro on ro.visit_id = t.vid and ro.status = 'completed' join clinic_reception.services s on s.id = ro.service_id)
  select coalesce((select jsonb_object_agg(k, amt) from (select k, round(sum(share), 2) amt from o group by k) z), '{}'::jsonb),
         coalesce((select sum(amount) from t), 0),
         coalesce((select sum(amount) from t where not exists (select 1 from o where o.id = t.id)), 0)
    into tr, tot, un;
  v := jsonb_set(v, '{rows}', coalesce((select jsonb_agg(e || jsonb_build_object('transport', coalesce((tr->>((e->>'service') || '|' || coalesce(e->>'specialty', '')))::numeric, 0),
          'net_after_transport', coalesce((e->>'net_margin')::numeric, 0) - coalesce((tr->>((e->>'service') || '|' || coalesce(e->>'specialty', '')))::numeric, 0)) order by ord)
        from jsonb_array_elements(coalesce(v->'rows', '[]'::jsonb)) with ordinality x(e, ord)), '[]'::jsonb));
  v := jsonb_set(v, '{totals}', coalesce(v->'totals', '{}'::jsonb) || jsonb_build_object('transport', tot, 'transport_unallocated', un,
         'net_after_transport', coalesce((v->'totals'->>'net_margin')::numeric, 0) - tot));
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_slot_occupancy(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('slot_occupancy');
  perform public.report_check_period(p_from, p_to);
  with av as (
    select a.provider_id, sum(extract(epoch from a.ends_at - a.starts_at) / 60) minutes
      from clinic_reception.availability a
      join public.report_workspaces(p_branch) ws on ws.workspace_id = a.workspace_id
     where (a.starts_at at time zone 'Africa/Cairo')::date between p_from and p_to
     group by a.provider_id),
  bk as (
    select ap.provider_id, count(*) appointments, sum(extract(epoch from ap.ends_at - ap.starts_at) / 60) minutes
      from clinic_reception.appointments ap
      join public.report_workspaces(p_branch) ws on ws.workspace_id = ap.workspace_id
     where ap.status <> 'cancelled' and coalesce(ap.source, '') <> 'sandbox' and (ap.starts_at at time zone 'Africa/Cairo')::date between p_from and p_to
     group by ap.provider_id),
  g as (
    select pr.name doctor, pr.department specialty, round(coalesce(av.minutes, 0)) available_minutes,
           round(coalesce(bk.minutes, 0)) booked_minutes, coalesce(bk.appointments, 0) appointments
      from clinic_reception.providers pr
      join public.report_workspaces(p_branch) ws on ws.workspace_id = pr.workspace_id
      left join av on av.provider_id = pr.id
      left join bk on bk.provider_id = pr.id
     where av.minutes is not null or bk.minutes is not null)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(jsonb_build_object('doctor', doctor, 'specialty', specialty, 'available_hours', round(available_minutes / 60.0, 1),
              'booked_hours', round(booked_minutes / 60.0, 1), 'appointments', appointments,
              'occupancy', case when available_minutes > 0 then round(100.0 * booked_minutes / available_minutes, 1) end)
              order by case when available_minutes > 0 then booked_minutes / available_minutes end desc nulls last, doctor) from g), '[]'::jsonb),
    'totals', (select jsonb_build_object('available_hours', round(coalesce(sum(available_minutes), 0) / 60.0, 1),
              'booked_hours', round(coalesce(sum(booked_minutes), 0) / 60.0, 1), 'appointments', coalesce(sum(appointments), 0),
              'occupancy', case when sum(available_minutes) > 0 then round(100.0 * sum(booked_minutes) filter (where available_minutes > 0) / sum(available_minutes), 1) end) from g))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_social_cases(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v jsonb; mny boolean; nm boolean; meta_ok boolean;
  ads_msgs numeric := 0; ads_spend numeric := 0;
begin
  perform public.report_require('social_cases');
  perform public.report_check_period(p_from, p_to);
  mny := public.money_scope() = 'all';
  nm := coalesce(public.can_access_leads(), false) or coalesce(public.has_archive_access(), false);
  meta_ok := p_branch is null or p_branch = public.default_branch_id();   -- Meta pages belong to the default branch (same rule as report_ad_funnel)
  if meta_ok then
    select coalesce(sum(msg_started), 0), coalesce(sum(spend), 0) into ads_msgs, ads_spend from public.meta_ads_daily where day between p_from and p_to;
  end if;

  with ld as (   -- leads of the period that came from social / ads
    select l.id, l.customer_name, l.source, l.assigned_to, l.current_status, l.received_at,
           (select min(la.attempt_date) from public.lead_attempts la where la.lead_id = l.id) first_at,
           (select count(*) from public.lead_attempts la where la.lead_id = l.id) attempts,
           public.lead_counts_booked(l.id) booked, public.lead_counts_attended(l.id) attended
      from public.leads l
     where (l.received_at at time zone 'Africa/Cairo')::date between p_from and p_to
       and (p_branch is null or l.branch_id = p_branch)
       and (l.source in ('whatsapp', 'messenger', 'instagram', 'facebook', 'facebook_form') or l.acquisition_type = 'ad')),
  ap as (        -- bookings of the period, live workspaces, not cancelled
    select a.id, a.status, a.source asrc, a.created_at, a.starts_at, a.patient_id, a.workspace_id,
           t.lead_id, t.source tsrc, coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')) campaign, t.campaign_id,
           coalesce((select clinic_reception.lead_sourced(a.id)), false) lead_driven
      from clinic_reception.appointments a
      join public.report_workspaces(p_branch) w on w.workspace_id = a.workspace_id
      left join clinic_reception.attributions t on t.appointment_id = a.id
     where (a.created_at at time zone 'Africa/Cairo')::date between p_from and p_to
       and a.status <> 'cancelled' and coalesce(a.source, '') <> 'sandbox'),
  cs as (
    select ap.*,
           case when ap.lead_driven then 'lead'
                when ap.lead_id is null and ap.asrc in ('whatsapp', 'messenger', 'instagram', 'facebook', 'facebook_form', 'ad') then 'direct'
                when ap.lead_id is null and coalesce(ap.asrc, 'unknown') in ('unknown', '') and (ap.created_at at time zone 'Africa/Cairo')::date < date '2026-12-02' then 'unknown_old'
                else null end kind,
           case when ap.lead_driven then coalesce(ap.tsrc, ap.asrc) else ap.asrc end src
      from ap),
  c as (
    select cs.*, (cs.status in ('arrived', 'completed')) came, mo.billed, mo.discount, mo.collected, mo.doctor, mo.referral, mo.platform, mo.supplies,
           cp.name pname
      from cs
      left join lateral clinic_reception.social_case_money(cs.id) mo on true
      left join clinic_reception.patients cp on cp.id = cs.patient_id
     where cs.kind is not null),
  pre as (       -- cash taken and not yet on any invoice, per patient of these cases
    select coalesce(sum(greatest(x.cash - x.used, 0)), 0) amt
      from (select p.patient_id,
                   coalesce((select sum(py.amount) from clinic_reception.payments py where py.patient_id = p.patient_id and py.workspace_id = p.workspace_id), 0) cash,
                   coalesce((select sum(al.amount) from clinic_reception.allocations al join clinic_reception.payments py on py.id = al.payment_id
                              where py.patient_id = p.patient_id and py.workspace_id = p.workspace_id), 0) used
              from (select distinct patient_id, workspace_id from c where kind in ('lead', 'direct')) p) x),
  camp as (
    select coalesce(c.campaign, 'بدون حملة') campaign, count(*) bookings, count(*) filter (where came) attended, count(*) filter (where collected > 0) paid_cases,
           sum(collected) collected, c.campaign_id
      from c where kind in ('lead', 'direct') group by coalesce(c.campaign, 'بدون حملة'), c.campaign_id),
  bysrc as (
    select coalesce(src, 'unknown') source, kind, count(*) bookings, count(*) filter (where came) attended, count(*) filter (where collected > 0) paid_cases, sum(collected) collected
      from c where kind in ('lead', 'direct') group by coalesce(src, 'unknown'), kind),
  fu as (
    select coalesce(ad.name, 'مش متوزع') employee, count(*) leads, count(ld.first_at) contacted, count(*) filter (where ld.first_at is null) untouched,
           count(*) filter (where ld.booked) booked, coalesce(sum(ld.attempts), 0) attempts
      from ld left join public.admins ad on ad.id = ld.assigned_to group by ad.name),
  tot as (
    select count(*) filter (where kind in ('lead', 'direct')) bookings, count(*) filter (where kind = 'lead') lead_bookings, count(*) filter (where kind = 'direct') direct_bookings,
           count(*) filter (where kind in ('lead', 'direct') and came) attended, count(*) filter (where kind in ('lead', 'direct') and collected > 0) paid_cases,
           count(*) filter (where kind = 'unknown_old') unk_bookings, count(*) filter (where kind = 'unknown_old' and came) unk_attended,
           coalesce(sum(collected) filter (where kind = 'unknown_old'), 0) unk_collected,
           coalesce(sum(billed) filter (where kind in ('lead', 'direct')), 0) billed, coalesce(sum(discount) filter (where kind in ('lead', 'direct')), 0) discount,
           coalesce(sum(collected) filter (where kind in ('lead', 'direct')), 0) collected, coalesce(sum(doctor) filter (where kind in ('lead', 'direct')), 0) doctor,
           coalesce(sum(referral) filter (where kind in ('lead', 'direct')), 0) referral, coalesce(sum(platform) filter (where kind in ('lead', 'direct')), 0) platform,
           coalesce(sum(supplies) filter (where kind in ('lead', 'direct')), 0) supplies from c)
  select jsonb_build_object(
    'from', p_from, 'to', p_to, 'money', mny, 'names', nm, 'cohort', 'booking_date',
    'spend_label', 'صرف ميتا بس (الإعلانات الممولة على صفحات ميتا)',
    'messages', jsonb_build_object('meta_conversations', case when meta_ok then ads_msgs end, 'recorded_leads', (select count(*) from ld),
                                   'gap', case when meta_ok then ads_msgs - (select count(*) from ld) end, 'meta_included', meta_ok),
    'funnel', (select jsonb_build_object(
        'leads', (select count(*) from ld), 'leads_contacted', (select count(first_at) from ld), 'leads_booked', (select count(*) from ld where booked),
        'leads_attended', (select count(*) from ld where attended),
        'bookings', tot.bookings, 'lead_bookings', tot.lead_bookings, 'direct_bookings', tot.direct_bookings, 'attended', tot.attended, 'paid_cases', tot.paid_cases,
        'unknown_old_bookings', tot.unk_bookings, 'unknown_old_attended', tot.unk_attended,
        'unknown_old_collected', case when mny then tot.unk_collected end) from tot),
    'by_source', coalesce((select jsonb_agg(jsonb_build_object('source', source, 'kind', kind, 'bookings', bookings, 'attended', attended, 'paid_cases', paid_cases,
        'collected', case when mny then collected end) order by bookings desc, source) from bysrc), '[]'::jsonb),
    'by_campaign', coalesce((select jsonb_agg(jsonb_build_object('campaign', campaign, 'bookings', bookings, 'attended', attended, 'paid_cases', paid_cases,
        'collected', case when mny then collected end,
        'spend', case when mny and meta_ok then (select sum(d.spend) from public.meta_ads_daily d where d.campaign_id = camp.campaign_id and d.day between p_from and p_to) end)
        order by bookings desc, campaign) from camp), '[]'::jsonb),
    'money_lines', case when mny then (select jsonb_build_object(
        'billed', tot.billed, 'discount', tot.discount, 'collected', tot.collected, 'remaining', greatest(tot.billed - tot.collected, 0),
        'pre_invoice_cash', (select amt from pre), 'doctor', tot.doctor, 'referral', tot.referral, 'platform', tot.platform, 'supplies', tot.supplies,
        'net_center', tot.collected - tot.doctor - tot.referral - tot.platform - tot.supplies,
        'ad_spend', case when meta_ok then ads_spend end,
        'net_after_marketing', case when meta_ok then tot.collected - tot.doctor - tot.referral - tot.platform - tot.supplies - ads_spend end,
        'cost_per_paid_case', case when meta_ok and tot.paid_cases > 0 then round(ads_spend / tot.paid_cases, 2) end) from tot) end,
    'followup', coalesce((select jsonb_agg(to_jsonb(fu) order by leads desc, employee) from fu), '[]'::jsonb),
    'unbooked', coalesce((select jsonb_agg(jsonb_build_object('lead_id', x.id, 'name', case when nm then x.customer_name end, 'source', x.source, 'status', x.current_status,
        'employee', x.employee, 'received_at', x.received_at, 'attempts', x.attempts, 'untouched', x.first_at is null) order by x.received_at desc)
        from (select ld.*, coalesce(ad.name, 'مش متوزع') employee from ld left join public.admins ad on ad.id = ld.assigned_to where not ld.booked order by ld.received_at desc limit 500) x), '[]'::jsonb),
    'unbooked_total', (select count(*) from ld where not booked),
    'cases', coalesce((select jsonb_agg(jsonb_build_object('appointment_id', x.id, 'name', case when nm then x.pname end, 'kind', x.kind, 'source', x.src, 'campaign', x.campaign,
        'booked_at', x.created_at, 'visit_at', x.starts_at, 'status', x.status, 'attended', x.came, 'collected', case when mny then x.collected end,
        'billed', case when mny then x.billed end) order by x.created_at desc)
        from (select * from c where kind is not null order by created_at desc limit 1500) x), '[]'::jsonb),
    'cases_total', (select count(*) from c))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_social_cases_detail(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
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
end $function$
;
CREATE OR REPLACE FUNCTION public.report_staff_productivity(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('staff_productivity');
  perform public.report_check_period(p_from, p_to);
  with bk as (select a.created_by id, count(*) n, count(*) filter (where a.status in ('arrived', 'completed')) attended
                from clinic_reception.appointments a join public.report_workspaces(p_branch) w on w.workspace_id = a.workspace_id
               where a.created_at >= public.staff_bd_lo(p_from) and a.created_at < public.staff_bd_lo(p_to + 1) and coalesce(a.source, '') <> 'sandbox' group by a.created_by),
  vi as (select vs.opened_by id, count(*) n from clinic_reception.visits vs join public.report_workspaces(p_branch) w on w.workspace_id = vs.workspace_id
          where vs.opened_at >= public.staff_bd_lo(p_from) and vs.opened_at < public.staff_bd_lo(p_to + 1) group by vs.opened_by),
  py as (select p.created_by id, count(*) n, sum(p.amount) amount from clinic_reception.payments p join public.report_workspaces(p_branch) w on w.workspace_id = p.workspace_id
          where (p.created_at at time zone 'Africa/Cairo')::date between p_from and p_to group by p.created_by),
  la as (select employee_id id, count(*) n, count(distinct lead_id) leads, count(*) filter (where result = 'answered') answered
           from public.lead_attempts where attempt_date >= public.staff_bd_lo(p_from) and attempt_date < public.staff_bd_lo(p_to + 1) and (p_branch is null or exists (select 1 from public.leads lx where lx.id = public.lead_attempts.lead_id and lx.branch_id = p_branch)) group by employee_id),
  lb as (select assigned_to id, count(*) assigned, count(*) filter (where public.lead_counts_booked(id)) booked
           from public.leads where received_at >= public.staff_bd_lo(p_from) and received_at < public.staff_bd_lo(p_to + 1) and (p_branch is null or branch_id = p_branch) group by assigned_to),
  ids as (select id from bk union select id from vi union select id from py union select id from la union select id from lb),
  r as (
    select ad.name employee, ad.role, coalesce(bk.n, 0) bookings, coalesce(bk.attended, 0) bookings_attended, coalesce(vi.n, 0) visits_opened,
           coalesce(py.n, 0) payments, coalesce(py.amount, 0) collected, coalesce(la.n, 0) lead_attempts, coalesce(la.answered, 0) answered_calls,
           coalesce(lb.assigned, 0) leads_assigned, coalesce(lb.booked, 0) leads_booked,
           case when coalesce(lb.assigned, 0) > 0 then round(100.0 * lb.booked / lb.assigned, 1) end conversion
      from ids join public.admins ad on ad.id = ids.id and not clinic_finance.is_test('admin', ad.id::text)
      left join bk on bk.id = ids.id left join vi on vi.id = ids.id left join py on py.id = ids.id left join la on la.id = ids.id left join lb on lb.id = ids.id)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(r) order by bookings + lead_attempts desc, employee) from r), '[]'::jsonb),
    'totals', (select jsonb_build_object('bookings', coalesce(sum(bookings), 0), 'visits_opened', coalesce(sum(visits_opened), 0), 'payments', coalesce(sum(payments), 0),
              'collected', coalesce(sum(collected), 0), 'lead_attempts', coalesce(sum(lead_attempts), 0), 'leads_assigned', coalesce(sum(leads_assigned), 0),
              'leads_booked', coalesce(sum(leads_booked), 0)) from r))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_stock_out(p_from date, p_to date, p_branch uuid)
 RETURNS TABLE(day date, location_id uuid, location text, branch_name text, is_pharmacy boolean, item_id uuid, item text, category text, unit text, is_medicine boolean, reason text, quantity numeric, cost numeric, sale numeric, order_id uuid, service text, specialty text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select (m.occurred_at at time zone 'Africa/Cairo')::date, loc.location_id, loc.location, loc.branch_name, loc.is_pharmacy,
         i.id, i.name, i.category, i.base_unit,
         (loc.is_pharmacy or i.category ~ '(ادوية|أدوية|دواء|دوا)'),
         case when rm.kind = 'included' then 'included' when rm.kind = 'sale' or m.movement_type = 'sale' then 'sold'
              when m.movement_type in ('waste', 'expired') then m.movement_type when m.movement_type = 'transfer_out' then 'transfer'
              when m.movement_type = 'count_adjustment' then 'count' else 'issued' end,
         -m.quantity_delta, round(-m.quantity_delta * m.unit_cost, 2), round(-m.quantity_delta * m.unit_sale_price, 2),
         o.id, s.name, s.department
    from public.inventory_movements m
    join public.report_locations(p_branch) loc on loc.location_id = m.location_id
    join public.inventory_items i on i.id = m.item_id
    left join clinic_reception.movements rm on rm.inventory_movement_id = m.id
    left join clinic_reception.orders o on rm.kind = 'included' and o.id = rm.source_id
    left join clinic_reception.services s on s.id = o.service_id
   where m.quantity_delta < 0 and (m.occurred_at at time zone 'Africa/Cairo')::date between p_from and p_to
$function$
;
CREATE OR REPLACE FUNCTION public.report_stock_shortage_expiry(p_as_of date DEFAULT NULL::date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare d date := coalesce(p_as_of, (now() at time zone 'Africa/Cairo')::date); v jsonb;
begin
  perform public.report_require('stock_shortage_expiry');
  with mv as (
    select m.item_id, m.location_id, m.lot_id, m.quantity_delta
      from public.inventory_movements m join public.report_locations(p_branch) l on l.location_id = m.location_id
     where (m.occurred_at at time zone 'Africa/Cairo')::date <= d),
  onhand as (select item_id, sum(quantity_delta) qty from mv group by item_id),
  short as (
    select i.name item, i.category, i.base_unit unit, coalesce(o.qty, 0) on_hand, i.minimum_quantity minimum, i.minimum_quantity - coalesce(o.qty, 0) gap
      from public.inventory_items i left join onhand o on o.item_id = i.id
     where i.active and i.minimum_quantity > 0 and coalesce(o.qty, 0) < i.minimum_quantity),
  lots as (
    select i.name item, l.lot_number, l.expiry_date, loc.location, sum(mv.quantity_delta) qty
      from mv join public.inventory_lots l on l.id = mv.lot_id join public.inventory_items i on i.id = l.item_id
      join public.report_locations(p_branch) loc on loc.location_id = mv.location_id
     where l.expiry_date is not null group by i.name, l.lot_number, l.expiry_date, loc.location
    having sum(mv.quantity_delta) > 0 and l.expiry_date <= d + 60)
  select jsonb_build_object(
    'as_of', d,
    'rows', coalesce((select jsonb_agg(to_jsonb(short) order by gap desc, item) from short), '[]'::jsonb),
    'expiry', coalesce((select jsonb_agg(jsonb_build_object('item', item, 'lot', lot_number, 'location', location, 'quantity', qty,
              'expiry_date', expiry_date, 'days_left', expiry_date - d) order by expiry_date, item) from lots), '[]'::jsonb),
    'totals', jsonb_build_object('short_items', (select count(*) from short),
              'expired_lots', (select count(*) from lots where expiry_date < d),
              'expiring_lots', (select count(*) from lots where expiry_date between d and d + 60)))
    into v;
  return v || public.report_stock_health(p_branch);
end $function$
;
CREATE OR REPLACE FUNCTION public.report_supplies_consumption(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
      declare r jsonb := clinic_reception.report_supplies_consumption_full(p_from, p_to, p_branch); see boolean := clinic_reception.can_see_cost();
      begin
        if not see then r := clinic_reception.strip_cost(r, array['cost', 'included_cost', 'loss_cost', 'sold_cost', 'margin', 'variance_value']); end if;
        return case when jsonb_typeof(r) = 'object' then r || jsonb_build_object('can_see_cost', see) else r end;
      end $function$
;
CREATE OR REPLACE FUNCTION public.report_targets_admin(p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_month date := date_trunc('month', coalesce(nullif(p_payload->>'month', '')::date, clinic_reception.business_day(now())))::date;
        v_me uuid := public.my_admin_id(); v_appr boolean := public.report_target_is_approver(); v_before jsonb; v_row public.report_targets%rowtype;
        v_metric text := p_payload->>'metric'; v_period text := coalesce(nullif(p_payload->>'period', ''), 'month'); v_start date; v_campaign text := nullif(btrim(coalesce(p_payload->>'campaign_code', '')), '');
begin
  if not public.report_target_can_propose() then raise exception 'مالكش صلاحية على التارجت'; end if;
  if p_action = 'set' then
    if public.report_metric_meta(v_metric) is null then raise exception 'مؤشر غير معروف'; end if;
    if v_period not in ('month', 'quarter', 'year') then raise exception 'المدة لازم شهر أو 3 شهور أو سنة'; end if;
    if v_period <> 'month' and v_metric = 'campaign_cost_per_booking' then raise exception 'تارجت الحملة شهري بس'; end if;
    v_start := case v_period when 'quarter' then date_trunc('quarter', v_month)::date when 'year' then date_trunc('year', v_month)::date else v_month end;
    if nullif(p_payload->>'admin_id', '') is not null and nullif(p_payload->>'role', '') is not null then raise exception 'اختار شخص أو دور، مش الاتنين'; end if;
    if coalesce((p_payload->>'target')::numeric, -1) < 0 then raise exception 'التارجت لازم رقم موجب'; end if;
    if v_metric = 'campaign_cost_per_booking' and v_campaign is null then raise exception 'اكتب كود الحملة'; end if;
    select to_jsonb(t) into v_before from public.report_targets t
     where coalesce(t.month, '0001-01-01') = case when v_metric = 'campaign_cost_per_booking' then '0001-01-01'::date else v_start end
       and coalesce(t.branch_id::text, '') = coalesce(p_payload->>'branch_id', '') and coalesce(t.admin_id::text, '') = coalesce(p_payload->>'admin_id', '')
       and coalesce(t.role, '') = coalesce(p_payload->>'role', '') and t.metric = v_metric and coalesce(t.campaign_code, '') = coalesce(v_campaign, '') and t.status <> 'rejected' and t.period = v_period;
    if v_before is not null then
      update public.report_targets set status = 'rejected', note = left(note || ' (اتستبدل)', 300) where id = (v_before->>'id')::uuid;
    end if;
    insert into public.report_targets(metric, period, month, campaign_code, branch_id, admin_id, role, target, note, status, proposed_by, approved_by, approved_at)
    values (v_metric, v_period, case when v_metric = 'campaign_cost_per_booking' then null else v_start end, v_campaign,
            nullif(p_payload->>'branch_id', '')::uuid, nullif(p_payload->>'admin_id', '')::uuid, nullif(p_payload->>'role', ''),
            (p_payload->>'target')::numeric, coalesce(p_payload->>'note', ''), case when v_appr then 'approved' else 'pending' end,
            v_me, case when v_appr then v_me end, case when v_appr then now() end);
    insert into public.report_access_audit(report_code, actor, before, after) values ('targets', v_me, coalesce(v_before, '{}'::jsonb), p_payload);
  elsif p_action in ('approve', 'reject') then
    if not v_appr then raise exception 'الموافقة على التارجت للمالك بس'; end if;
    update public.report_targets set status = case when p_action = 'approve' then 'approved' else 'rejected' end, approved_by = v_me, approved_at = now(),
           note = case when p_action = 'reject' and coalesce(p_payload->>'note', '') <> '' then left(note || ' — رفض: ' || (p_payload->>'note'), 300) else note end
     where id = (p_payload->>'id')::uuid and status = 'pending' returning * into v_row;
    if not found then raise exception 'التارجت مش مستني موافقة'; end if;
    insert into public.report_access_audit(report_code, actor, before, after) values ('targets', v_me, jsonb_build_object('id', v_row.id), jsonb_build_object('status', v_row.status));
  elsif p_action = 'delete' then
    delete from public.report_targets where id = (p_payload->>'id')::uuid and (v_appr or (proposed_by = v_me and status = 'pending')) returning to_jsonb(report_targets) into v_before;
    if v_before is null then raise exception 'مينفعش تمسح التارجت ده'; end if;
    insert into public.report_access_audit(report_code, actor, before, after) values ('targets', v_me, v_before, '{}'::jsonb);
  elsif p_action = 'editors_set' then
    if not v_appr then raise exception 'المالك بس بيحدد مين يقترح التارجت'; end if;
    select coalesce(jsonb_agg(admin_id), '[]'::jsonb) into v_before from public.report_target_editors;
    delete from public.report_target_editors;
    insert into public.report_target_editors(admin_id, added_by)
    select distinct a.id, v_me from jsonb_array_elements_text(coalesce(p_payload->'admin_ids', '[]'::jsonb)) x join public.admins a on a.id = x::uuid;
    insert into public.report_access_audit(report_code, actor, before, after) values ('target_editors', v_me, jsonb_build_object('editors', v_before), p_payload);
  elsif p_action <> 'list' then raise exception 'إجراء غير معروف';
  end if;
  return jsonb_build_object('month', v_month, 'is_approver', v_appr,
    'targets', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'branch_id', t.branch_id, 'admin_id', t.admin_id, 'admin', a.name, 'role', t.role,
                 'metric', t.metric, 'period', t.period, 'campaign_code', t.campaign_code, 'meta', public.report_metric_meta(t.metric), 'target', t.target, 'note', t.note,
                 'status', t.status, 'proposed_by', pb.name, 'approved_by', ab.name, 'mine', t.proposed_by = v_me)
                 order by t.status desc, t.metric, a.name)
                 from public.report_targets t left join public.admins a on a.id = t.admin_id left join public.admins pb on pb.id = t.proposed_by
                 left join public.admins ab on ab.id = t.approved_by
                where (t.month = v_month or t.month is null) and t.status <> 'rejected'), '[]'::jsonb),
    'metrics', (select jsonb_agg(jsonb_build_object('key', m, 'meta', public.report_metric_meta(m))) from unnest(array['branch_revenue', 'branch_visits', 'new_leads',
                 'cost_per_lead', 'bookings', 'lead_attempts', 'leads_booked', 'lead_first_response_minutes', 'campaign_cost_per_booking', 'reception_arrivals', 'reception_collected', 'nursing_services', 'nursing_revenue',
                 'cs_lead_attempts', 'cs_revenue']) m),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'role', role) order by name), '[]'::jsonb) from public.admins where active),
    'editors', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name) order by a.name), '[]'::jsonb)
                  from public.report_target_editors e join public.admins a on a.id = e.admin_id),
    'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name)), '[]'::jsonb) from public.inventory_branches where active));
end $function$
;
CREATE OR REPLACE FUNCTION public.report_targets_vs_actual(p_month date DEFAULT NULL::date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare m date := date_trunc('month', coalesce(p_month, clinic_reception.business_day(now())))::date; v jsonb;
begin
  perform public.report_require('targets_vs_actual');
  with t as (
    select t.*, a.name admin_name, public.report_metric_meta(t.metric) meta,
           public.report_metric_actual(t.metric, m, coalesce(t.branch_id, p_branch), t.admin_id, t.role, t.campaign_code) actual
      from public.report_targets t left join public.admins a on a.id = t.admin_id
     where t.status = 'approved' and t.period = 'month' and (t.month = m or t.month is null) and (p_branch is null or t.branch_id is null or t.branch_id = p_branch)),
  r as (
    select coalesce(admin_name, case when campaign_code is not null then 'حملة ' || campaign_code when role is not null then 'دور: ' || role else 'الفرع' end) owner,
           role, metric, meta->>'label' label, meta->>'unit' unit, (meta->>'lower_better')::boolean lower_better, target, actual,
           case when target > 0 and actual is not null then
             round(case when (meta->>'lower_better')::boolean then 100 * target / nullif(actual, 0) else 100 * actual / target end, 1) end achievement
      from t)
  select jsonb_build_object('month', m,
    'pending', (select count(*) from public.report_targets where status = 'pending' and (month = m or month is null)),
    'rows', coalesce((select jsonb_agg(to_jsonb(r) order by owner, label) from r), '[]'::jsonb),
    'totals', (select jsonb_build_object('targets', count(*), 'met', count(*) filter (where achievement >= 100),
              'avg_achievement', round(avg(least(achievement, 150)), 1)) from r))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_tax_position(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('tax_position');
  perform public.report_check_period(p_from, p_to);
  with gl as (select * from public.report_gl(null) where account like '214%' or account = '1143'),
  g as (
    select gl.account, gl.account_name, (gl.account = '1143') recoverable,
           (select string_agg(t.name, '، ') from clinic_finance.tax_types t where t.liability_account = gl.account) tax_types,
           coalesce(sum(case when gl.account = '1143' then debit - credit else credit - debit end) filter (where day < p_from), 0) opening,
           coalesce(sum(case when gl.account = '1143' then debit else credit end) filter (where day between p_from and p_to), 0) accrued,
           coalesce(sum(case when gl.account = '1143' then credit else debit end) filter (where day between p_from and p_to), 0) settled,
           coalesce(sum(case when gl.account = '1143' then debit - credit else credit - debit end) filter (where day <= p_to), 0) closing
      from gl group by gl.account, gl.account_name)
  select jsonb_build_object(
    'scope', 'company', 'e_invoice', false,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('account', account, 'name', account_name, 'tax_types', tax_types, 'recoverable', recoverable,
              'opening', round(opening, 2), 'accrued', round(accrued, 2), 'settled', round(settled, 2), 'closing', round(closing, 2)) order by recoverable, account)
              from g where opening <> 0 or accrued <> 0 or settled <> 0 or closing <> 0), '[]'::jsonb),
    'totals', (select jsonb_build_object('payable', coalesce(sum(closing) filter (where not recoverable), 0), 'recoverable', coalesce(sum(closing) filter (where recoverable), 0),
              'accrued', coalesce(sum(accrued) filter (where not recoverable), 0), 'settled', coalesce(sum(settled) filter (where not recoverable), 0),
              'net_due', coalesce(sum(closing) filter (where not recoverable), 0) - coalesce(sum(closing) filter (where recoverable), 0)) from g))
    || public.report_gl_health(null)
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_top_services(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; f_ord text := case when p_filters->>'order' = 'revenue' then 'revenue' else 'count' end;
begin
  perform public.report_require('top_services');
  perform public.report_check_period_long(p_from, p_to);
  with l as (select * from public.report_case_lines_f(p_from, p_to, p_branch, coalesce(p_filters, '{}'::jsonb))),
  t as (select coalesce(sum(net), 0) net from l),
  g as (select coalesce(service_name, '—') service, max(specialty) specialty, count(*) services, count(distinct visit_id) cases,
               sum(gross) gross, sum(discount) discount, sum(net) net from l group by coalesce(service_name, '—')),
  r as (select g.*, row_number() over (order by case when f_ord = 'revenue' then g.net else g.services end desc, g.net desc, g.service) rn from g)
  select jsonb_build_object(
    'order', f_ord,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('rank', rn, 'service', service, 'specialty', specialty, 'services', services, 'cases', cases,
              'gross', gross, 'discount', discount, 'net', net, 'share', case when (select net from t) > 0 then round(net * 100 / (select net from t), 1) end) order by rn)
              from r where rn <= 100), '[]'::jsonb),
    'totals', (select jsonb_build_object('services', count(*), 'cases', count(distinct visit_id), 'gross', coalesce(sum(gross), 0),
              'discount', coalesce(sum(discount), 0), 'net', coalesce(sum(net), 0), 'distinct_services', (select count(*) from g)) from l),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_unbilled_services(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('unbilled_services');
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from > 366 then raise exception 'راجع الفترة'; end if;
  with o as (select * from public.report_orders(p_from, p_to, p_branch) where not invoiced and not package_covered)
  select jsonb_build_object(
    'rows', coalesce(jsonb_agg(jsonb_build_object('branch', branch_name, 'day', day, 'patient_file', patient_file, 'service', service_name,
              'specialty', specialty, 'doctor', provider_name, 'value', net, 'age_days', clinic_reception.business_day(now()) - day) order by day, service_name), '[]'::jsonb),
    'totals', jsonb_build_object('count', count(*), 'value', coalesce(sum(net), 0)))
    into v from o;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_waiting_time(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('waiting_time');
  perform public.report_check_period(p_from, p_to);
  with a as (
    select ap.id, pr.name doctor, pr.department specialty, ap.starts_at,
           coalesce(ap.arrived_at, vs.opened_at) arrived,
           (select min(o.completed_at) from clinic_reception.orders o where o.visit_id = vs.id and o.status = 'completed') done
      from clinic_reception.appointments ap
      join public.report_workspaces(p_branch) w on w.workspace_id = ap.workspace_id
      join clinic_reception.providers pr on pr.id = ap.provider_id
      join clinic_reception.visits vs on vs.appointment_id = ap.id
     where coalesce(ap.source, '') <> 'sandbox' and (ap.starts_at at time zone 'Africa/Cairo')::date between p_from and p_to),
  x as (select *, extract(epoch from arrived - starts_at) / 60 late_min,
               extract(epoch from done - greatest(arrived, starts_at)) / 60 wait_min from a where arrived is not null),
  g as (
    select doctor, specialty, count(*) visits, round(avg(wait_min) filter (where wait_min >= 0)::numeric, 1) avg_wait,
           round((percentile_cont(0.5) within group (order by wait_min) filter (where wait_min >= 0))::numeric, 1) median_wait,
           count(*) filter (where wait_min > 30) over_30, count(*) filter (where wait_min > 60) over_60,
           round(avg(late_min) filter (where late_min > 0)::numeric, 1) avg_patient_late, count(*) filter (where done is null) not_finished
      from x group by doctor, specialty)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(to_jsonb(g) order by avg_wait desc nulls last, doctor) from g), '[]'::jsonb),
    'by_hour', coalesce((select jsonb_agg(jsonb_build_object('hour', h, 'avg_wait', w) order by h)
              from (select extract(hour from starts_at at time zone 'Africa/Cairo')::int h, round(avg(wait_min)::numeric, 1) w from x where wait_min >= 0 group by 1) z), '[]'::jsonb),
    'totals', (select jsonb_build_object('visits', count(*), 'avg_wait', round(avg(wait_min) filter (where wait_min >= 0)::numeric, 1),
              'over_30', count(*) filter (where wait_min > 30), 'over_60', count(*) filter (where wait_min > 60),
              'not_finished', count(*) filter (where done is null)) from x))
    into v;
  return v;
end $function$
;
CREATE OR REPLACE FUNCTION public.report_workspaces(p_branch uuid)
 RETURNS TABLE(workspace_id uuid, branch_id uuid, branch_name text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select w.id, w.branch_id, coalesce(b.name, 'بدون فرع')
    from clinic_reception.workspaces w left join public.inventory_branches b on b.id = w.branch_id
   where w.mode = 'live' and (p_branch is null or w.branch_id = p_branch)
$function$
;
CREATE OR REPLACE FUNCTION public.sees_all_branches()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')) $function$
;
