-- dept_net_month: nursing is INDICATIVE too; the center = reception collections only (owner 2026-12-07, via main chat 7:
-- «التمريض أ زي خدمة العملاء، دايما الاستقبال هو مصدر التحصيل المعتمد لغاية ما يبقي في فريق محاسبة خزن وتحصيل»).
--   * 'reception'        : unchanged — payments collected by reception staff, their pro-rata costs, and the WHOLE overhead (it is the only base).
--   * 'nursing'          : revenue = orders.net_revenue of completed orders done by nursing staff (HR's nursing_revenue, unchanged), but no
--                          performer fees / cuts / supplies / overhead, net = revenue — a guide number for HR targets, like customer_service.
--   * 'customer_service' : unchanged (indicative since 20261205410000).
--   * 'center'           : = the reception row only (revenue, costs, overhead, net); nursing and CS money is already inside reception's collections.
-- Columns / signature unchanged. HR: public.staff_net_ratio('nursing', m) = net / revenue becomes 1, so a nursing NET target now counts the
-- nurse's full revenue (indicative) — same as customer service. Read-only; nothing else changes.
-- Rollback: supabase/rollbacks/20261207800000_dept_net_nursing_indicative.rollback.sql (restores the 20261205410000 body).
-- Live dry-run: tests/dept-net-nursing-indicative-live-rollback.sql
begin;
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

commit;
