-- Live dry-run for 20261207800000_dept_net_nursing_indicative.sql — ONE transaction ending in ROLLBACK, nothing stays.
-- For this month and the previous one: center = reception only; nursing indicative (no costs / overhead, net = revenue, revenue unchanged);
-- reception revenue unchanged and carries the whole overhead; customer_service unchanged; HR's nursing net ratio = 1.
begin;
create temp table nn_res(n serial, step text, ok boolean, detail text);
create temp table nn_before as select 'this' m, * from clinic_finance.dept_net_month(clinic_reception.business_day(now()))
  union all select 'prev', * from clinic_finance.dept_net_month((date_trunc('month', clinic_reception.business_day(now())) - interval '1 day')::date);
-- >>> migration body >>>
do $$ begin
  if to_regprocedure('clinic_finance.dept_net_month(date)') is null or to_regprocedure('clinic_reception.lead_cs_responsible(uuid,uuid)') is null then
    raise exception 'طبّق 20261205380000 و20261205410000 الأول'; end if;
end $$;

create or replace function clinic_finance.dept_net_month(p_month date)
returns table(dept text, revenue numeric, performer_fees numeric, cuts numeric, supplies numeric, overhead_share numeric, net numeric,
              provisional boolean, overhead_total numeric, period_from date, period_to date)
language plpgsql security definer set search_path = pg_catalog, public as $$
declare m0 date; m1 date; t date; lo timestamptz; hi timestamptz; oh numeric; tot numeric; prov boolean;
begin
  m0 := date_trunc('month', coalesce(p_month, clinic_reception.business_day(now())))::date;
  m1 := (m0 + interval '1 month' - interval '1 day')::date;
  t := least(m1, clinic_reception.business_day(now()));
  lo := public.staff_bd_lo(m0); hi := public.staff_bd_lo(t + 1);
  prov := coalesce((select max(closed_through) from clinic_finance.periods), '-infinity'::date) < m1;
  create temp table if not exists dnm_rows(dept text, revenue numeric, fees numeric, cuts numeric, supplies numeric) on commit drop;
  truncate dnm_rows;
  -- reception: payments collected by reception staff; costs of the invoices those payments paid, pro-rata
  insert into dnm_rows
  select 'reception', p.amount,
         coalesce(sum(least(al.amount / nullif(i.amount, 0), 1) * c.fees), 0), coalesce(sum(least(al.amount / nullif(i.amount, 0), 1) * c.cuts), 0),
         coalesce(sum(least(al.amount / nullif(i.amount, 0), 1) * c.supplies), 0)
    from clinic_reception.payments p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
    left join clinic_reception.allocations al on al.payment_id = p.id
    left join clinic_reception.invoices i on i.id = al.invoice_id
    left join lateral clinic_finance.order_direct_costs(i.order_id) c on true
   where p.created_at >= lo and p.created_at < hi and public.staff_target_dept(p.created_by) = 'reception'
   group by p.id, p.amount;
  -- nursing: orders done by nursing staff, full costs
  insert into dnm_rows
  select 'nursing', o.net_revenue, 0, 0, 0                 -- indicative (owner 2026-12-07): no costs, no overhead, net = revenue
    from clinic_reception.orders o join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
   where o.status = 'completed' and o.completed_at >= lo and o.completed_at < hi
     and public.staff_target_dept(coalesce(o.performed_by, o.executed_by)) = 'nursing';
  -- customer service (owner 2026-12-05 «الحجز من الليد يتحسب لخدمة العملاء»): lead-sourced collections credited to a CS person (HR's rule)
  insert into dnm_rows
  select 'customer_service', r.collected, 0, 0, 0
    from clinic_reception.lead_revenue_rows(m0, t) r left join public.leads l on l.id = r.lead_id
   where clinic_reception.lead_sourced(r.appointment_id) and clinic_reception.lead_cs_responsible(r.appointment_id, r.lead_id) is not null;
  -- overhead: every expense line of the month not already counted per order
  select coalesce(sum(l.debit - l.credit), 0) into oh
    from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id join clinic_finance.accounts a on a.code = l.account and a.kind = 'expense'
   where e.business_date between m0 and t and e.source not like 'reception\_%' and l.account <> '5233';
  -- bridge: an open month uses at least the owner's fixed monthly amount, pro-rated to the days so far
  if prov then
    oh := greatest(oh, round(coalesce((select f.amount from clinic_finance.monthly_fixed_overhead f where f.month_key = to_char(m0, 'YYYY-MM')),
                                      (select f.amount from clinic_finance.monthly_fixed_overhead f where f.month_key = 'default'), 0)
                             * ((t - m0 + 1)::numeric / (m1 - m0 + 1)), 2));
  end if;
  select coalesce(sum(x.revenue), 0) into tot from dnm_rows x where x.dept = 'reception';   -- only reception collections are the center's income (owner 2026-12-07)
  return query
  with d as (select x.dept, round(coalesce(sum(x.revenue), 0), 2) rev, round(coalesce(sum(x.fees), 0), 2) fe, round(coalesce(sum(x.cuts), 0), 2) cu, round(coalesce(sum(x.supplies), 0), 2) su
               from (select unnest(array['reception', 'nursing', 'customer_service']) dept, 0::numeric revenue, 0::numeric fees, 0::numeric cuts, 0::numeric supplies
                     union all select * from dnm_rows) x group by x.dept),
  s as (select d.*, case when d.dept = 'reception' and tot > 0 then round(oh * d.rev / tot, 2) else 0 end oh_share from d)
  select s.dept, s.rev, s.fe, s.cu, s.su, s.oh_share, s.rev - s.fe - s.cu - s.su - s.oh_share, prov, round(oh, 2), m0, t from s
  union all
  select 'center', sum(s.rev), sum(s.fe), sum(s.cu), sum(s.su), sum(s.oh_share), sum(s.rev - s.fe - s.cu - s.su - s.oh_share), prov, round(oh, 2), m0, t
    from s where s.dept = 'reception'
  order by 1;
end $$;
revoke all on function clinic_finance.dept_net_month(date) from public, anon, authenticated;

-- <<< migration body <<<
create temp table nn_after as select 'this' m, * from clinic_finance.dept_net_month(clinic_reception.business_day(now()))
  union all select 'prev', * from clinic_finance.dept_net_month((date_trunc('month', clinic_reception.business_day(now())) - interval '1 day')::date);
select * from nn_after order by m, dept;
do $t$ declare mm text; f date; begin
  foreach mm in array array['this', 'prev'] loop
    begin
      insert into nn_res(step, ok, detail) select mm || ': center = reception only',
        c.revenue = r.revenue and c.net = r.net and c.overhead_share = r.overhead_share and c.performer_fees = r.performer_fees,
        'center ' || c.revenue || ' / reception ' || r.revenue
        from nn_after c, nn_after r where c.m = mm and r.m = mm and c.dept = 'center' and r.dept = 'reception';
    exception when others then insert into nn_res(step, ok, detail) values (mm || ': center = reception only', false, sqlerrm); end;
    begin
      insert into nn_res(step, ok, detail) select mm || ': nursing indicative (no costs, no overhead, net = revenue, revenue unchanged)',
        a.performer_fees = 0 and a.cuts = 0 and a.supplies = 0 and a.overhead_share = 0 and a.net = a.revenue and a.revenue = b.revenue,
        a.revenue || ' (before ' || b.revenue || ')'
        from nn_after a join nn_before b on b.m = a.m and b.dept = a.dept where a.m = mm and a.dept = 'nursing';
    exception when others then insert into nn_res(step, ok, detail) values (mm || ': nursing indicative', false, sqlerrm); end;
    begin
      insert into nn_res(step, ok, detail) select mm || ': reception revenue unchanged and carries the whole overhead',
        a.revenue = b.revenue and (abs(a.overhead_share - a.overhead_total) <= 0.01 or a.revenue = 0), a.overhead_share || ' / ' || a.overhead_total
        from nn_after a join nn_before b on b.m = a.m and b.dept = a.dept where a.m = mm and a.dept = 'reception';
    exception when others then insert into nn_res(step, ok, detail) values (mm || ': reception', false, sqlerrm); end;
    begin
      insert into nn_res(step, ok, detail) select mm || ': customer_service unchanged',
        a.revenue = b.revenue and a.net = b.net and a.overhead_share = 0, a.revenue::text
        from nn_after a join nn_before b on b.m = a.m and b.dept = a.dept where a.m = mm and a.dept = 'customer_service';
    exception when others then insert into nn_res(step, ok, detail) values (mm || ': customer_service', false, sqlerrm); end;
    begin
      select period_from into f from nn_after where m = mm and dept = 'center';
      insert into nn_res(step, ok, detail) select mm || ': HR nursing net ratio = 1 (or 0 with no revenue)',
        public.staff_net_ratio('nursing', f) = case when a.revenue = 0 then 0 else 1 end, public.staff_net_ratio('nursing', f)::text
        from nn_after a where a.m = mm and a.dept = 'nursing';
    exception when others then insert into nn_res(step, ok, detail) values (mm || ': HR nursing net ratio', false, sqlerrm); end;
  end loop;
  insert into nn_res(step, ok, detail) values ('dept_net_month still closed to clients', not has_function_privilege('authenticated', 'clinic_finance.dept_net_month(date)', 'execute'), '');
end $t$;
select n, step, ok, detail from nn_res order by n;
select case when bool_and(ok) and count(*) = 11 then 'VERDICT: PASS' else 'VERDICT: FAIL' end || ' (' || count(*) filter (where ok) || '/' || count(*) || ')' verdict from nn_res;
rollback;
