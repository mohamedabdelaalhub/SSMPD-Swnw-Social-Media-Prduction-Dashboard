-- Live dry-run for 20261205380000_dept_net_month.sql. ONE transaction ending in ROLLBACK, run as postgres (read-only function: nothing is
-- written but the function itself). For the current month and the previous one it checks: 4 rows; revenue per department = EXACTLY the
-- staff-target metric (public.staff_metric_actual) summed over that department's people; net = revenue − fees − cuts − supplies − overhead
-- share; the shares add up to the overhead; a signed-in user cannot call it. Prints the rows. Expected VERDICT: PASS (12/12).
begin;
select set_config('net_live.in_txn', 'yes', true);
create temp table nt_res(n serial, step text, ok boolean, detail text);
grant select, insert on nt_res to authenticated; grant usage on sequence nt_res_n_seq to authenticated;
do $p$ begin if current_setting('net_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if; end $p$;

-- >>> migration body >>>


do $$ begin
  if to_regprocedure('public.staff_target_dept(uuid)') is null or to_regprocedure('public.staff_bd_lo(date)') is null
     or to_regprocedure('clinic_reception.lead_revenue_rows(date,date)') is null or to_regprocedure('clinic_reception.lead_booking_agent(uuid)') is null
     or to_regprocedure('clinic_reception.platform_cut(uuid,numeric)') is null then raise exception 'مكونات التارجت / الإيراد مش موجودة'; end if;
  if to_regprocedure('clinic_finance.dept_net_month(date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.monthly_fixed_overhead(
  month_key text primary key check (month_key = 'default' or month_key ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  amount numeric not null check (amount >= 0 and amount <= 100000000), note text,
  set_by uuid references public.admins(id), set_at timestamptz not null default now());
alter table clinic_finance.monthly_fixed_overhead enable row level security;
revoke all on clinic_finance.monthly_fixed_overhead from public, anon, authenticated;

create function public.clinic_finance_fixed_overhead(p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); k text := nullif(btrim(coalesce(p_payload->>'month', '')), ''); amt numeric;
begin
  if me is null or not public.has_role('super_admin') then raise exception 'المصروفات الثابتة الشهرية للمالك (السوبر أدمن) بس' using errcode = '42501'; end if;
  if p_action = 'set' then
    if k is null or not (k = 'default' or k ~ '^[0-9]{4}-(0[1-9]|1[0-2])$') then raise exception 'اختار الشهر (YYYY-MM) أو default'; end if;
    amt := (p_payload->>'amount')::numeric;
    if amt is null or amt < 0 or amt > 100000000 or amt <> round(amt, 2) then raise exception 'المبلغ غير صالح'; end if;
    insert into clinic_finance.monthly_fixed_overhead(month_key, amount, note, set_by, set_at) values (k, amt, nullif(btrim(coalesce(p_payload->>'note', '')), ''), me, now())
      on conflict (month_key) do update set amount = excluded.amount, note = excluded.note, set_by = me, set_at = now();
    insert into clinic_finance.audit(actor, action, detail) values (me, 'fixed_overhead_set', jsonb_build_object('month', k, 'amount', amt, 'note', p_payload->>'note'));
  elsif p_action = 'clear' then
    delete from clinic_finance.monthly_fixed_overhead where month_key = k;
    if not found then raise exception 'مفيش مبلغ للشهر ده'; end if;
    insert into clinic_finance.audit(actor, action, detail) values (me, 'fixed_overhead_clear', jsonb_build_object('month', k));
  elsif p_action <> 'list' then raise exception 'إجراء غير معروف';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('month', month_key, 'amount', amount, 'note', note, 'set_at', set_at) order by month_key)
                     from clinic_finance.monthly_fixed_overhead), '[]'::jsonb);
end $$;
revoke all on function public.clinic_finance_fixed_overhead(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_fixed_overhead(text, jsonb) to authenticated;

-- direct costs of ONE order (full amounts; callers pro-rate)
create function clinic_finance.order_direct_costs(p_order uuid, out fees numeric, out cuts numeric, out supplies numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  with o as (select * from clinic_reception.orders where id = p_order and status = 'completed'),
  j as (select j.source, j.source_id, j.dimensions, l.account, l.debit, l.credit from o
          join clinic_reception.journal j on j.workspace_id = o.workspace_id and (j.source_id = o.id or j.dimensions->>'order_id' = o.id::text)
          join clinic_reception.journal_lines l on l.entry_id = j.id)
  select coalesce((select sum(case when account = '2120' then credit - debit else 0 end) from j
                    where (source in ('doctor_fee', 'doctor_contractual', 'doctor_credit_note', 'doctor_fee_platform', 'home_nurse_fee') and source_id = p_order)
                       or (source in ('home_nurse_adjust', 'doctor_fee_reroute_out', 'doctor_fee_reroute_in') and dimensions->>'order_id' = p_order::text)), 0)
         - coalesce((select sum(debit) from j where account = '1194' and ((source = 'doctor_receivable_platform' and source_id = p_order)
                       or (source = 'doctor_fee_reroute_paid' and dimensions->>'order_id' = p_order::text))), 0),
         coalesce((select sum(case when account = '2120' then credit - debit else 0 end) from j
                    where source in ('referral_fee', 'referral_reversal', 'referral_restore') and source_id = p_order), 0)
         + coalesce((select clinic_reception.platform_cut(o.id, round(o.price * o.quantity * (1 - o.discount / 100), 2)) from o), 0),
         coalesce((select o.cost from o), 0)
$$;
revoke all on function clinic_finance.order_direct_costs(uuid) from public, anon, authenticated;

create function clinic_finance.dept_net_month(p_month date)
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
  select 'nursing', o.net_revenue, c.fees, c.cuts, c.supplies
    from clinic_reception.orders o join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
    cross join lateral clinic_finance.order_direct_costs(o.id) c
   where o.status = 'completed' and o.completed_at >= lo and o.completed_at < hi
     and public.staff_target_dept(coalesce(o.performed_by, o.executed_by)) = 'nursing';
  -- customer service: lead collections by the booking agent (the rows already carry pro-rated doctor / referral / platform)
  insert into dnm_rows
  select 'customer_service', r.collected, r.doctor, r.referral + r.platform,
         coalesce(least(r.collected / nullif(i.amount, 0), 1) * (select c.supplies from clinic_finance.order_direct_costs(i.order_id) c), 0)
    from clinic_reception.lead_revenue_rows(m0, t) r left join public.leads l on l.id = r.lead_id
    left join clinic_reception.invoices i on i.id = r.invoice_id
   where public.staff_target_dept(coalesce(clinic_reception.lead_booking_agent(r.appointment_id), l.assigned_to)) = 'customer_service';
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
  select coalesce(sum(x.revenue), 0) into tot from dnm_rows x;
  return query
  with d as (select x.dept, round(coalesce(sum(x.revenue), 0), 2) rev, round(coalesce(sum(x.fees), 0), 2) fe, round(coalesce(sum(x.cuts), 0), 2) cu, round(coalesce(sum(x.supplies), 0), 2) su
               from (select unnest(array['reception', 'nursing', 'customer_service']) dept, 0::numeric revenue, 0::numeric fees, 0::numeric cuts, 0::numeric supplies
                     union all select * from dnm_rows) x group by x.dept),
  s as (select d.*, case when tot > 0 then round(oh * d.rev / tot, 2) else 0 end oh_share from d)
  select s.dept, s.rev, s.fe, s.cu, s.su, s.oh_share, s.rev - s.fe - s.cu - s.su - s.oh_share, prov, round(oh, 2), m0, t from s
  union all
  select 'center', sum(s.rev), sum(s.fe), sum(s.cu), sum(s.su), sum(s.oh_share), sum(s.rev - s.fe - s.cu - s.su - s.oh_share), prov, round(oh, 2), m0, t from s
  order by 1;
end $$;
revoke all on function clinic_finance.dept_net_month(date) from public, anon, authenticated;

-- <<< migration body <<<

create temp table nt_out as select 'this' m, * from clinic_finance.dept_net_month(clinic_reception.business_day(now()));
insert into nt_out select 'prev', * from clinic_finance.dept_net_month((date_trunc('month', clinic_reception.business_day(now())) - interval '1 day')::date);
select * from nt_out order by m, dept;

do $t$
declare mm text; r record; exp numeric; d text; met text; bad text := ''; f date; t date; u uuid := (select a.user_id from public.admins a where a.active and a.role = 'reception' and a.user_id is not null and not exists (select 1 from public.admin_extra_roles xr where xr.admin_id = a.id and xr.role in ('super_admin', 'general_manager', 'financial_manager', 'head_nursing', 'accountant')) order by a.created_at limit 1); ok boolean; e text;
begin
  foreach mm in array array['this', 'prev'] loop
    insert into nt_res(step, ok, detail) select mm || ': 4 rows', count(*) = 4, string_agg(dept, ',') from nt_out where m = mm;
    select period_from, period_to into f, t from nt_out where m = mm and dept = 'center';
    bad := '';
    foreach d in array array['reception', 'nursing', 'customer_service'] loop
      met := case d when 'reception' then 'reception_collected' when 'nursing' then 'nursing_revenue' else 'cs_revenue' end;
      select round(coalesce(sum(public.staff_metric_actual(met, f, t, a.id)), 0), 2) into exp from public.admins a where public.staff_target_dept(a.id) = d;
      select * into r from nt_out where m = mm and dept = d;
      if r.revenue is distinct from exp then bad := bad || d || ' ' || r.revenue || '≠' || exp || '; '; end if;
    end loop;
    insert into nt_res(step, ok, detail) values (mm || ': revenue = the target metrics exactly', bad = '', coalesce(nullif(bad, ''), 'ok ' || f || '..' || t));
    insert into nt_res(step, ok, detail) select mm || ': net identity on every row', bool_and(net = revenue - performer_fees - cuts - supplies - overhead_share), ''
      from nt_out where m = mm;
    insert into nt_res(step, ok, detail) select mm || ': overhead shares add up', abs(sum(overhead_share) filter (where dept <> 'center') - max(overhead_total)) <= 0.05
      or sum(revenue) filter (where dept <> 'center') = 0, sum(overhead_share) filter (where dept <> 'center') || ' / ' || max(overhead_total) from nt_out where m = mm;
  end loop;
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u::text, true);
  execute 'set local role authenticated'; ok := false;
  begin perform clinic_finance.dept_net_month(current_date); exception when others then ok := sqlstate = '42501'; e := sqlstate; end;
  execute 'reset role';
  insert into nt_res(step, ok, detail) values ('a signed-in user cannot call it', ok, coalesce(e, 'ALLOWED'));
end $t$;

-- fixed monthly overhead bridge: reception refused; owner sets 300000 for this month → this month's overhead ≥ the pro-rated amount
do $f$
declare u uuid := (select a.user_id from public.admins a where a.active and a.role = 'reception' and a.user_id is not null and not exists (select 1 from public.admin_extra_roles xr where xr.admin_id = a.id and xr.role in ('super_admin', 'general_manager', 'financial_manager', 'head_nursing', 'accountant')) order by a.created_at limit 1);
  owner_u uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'); ok boolean := false; e text; r record; m0 date; m1 date; t date; expv numeric;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_fixed_overhead('set', jsonb_build_object('month', 'default', 'amount', 1)); exception when others then ok := sqlstate = '42501'; e := sqlstate; end;
  execute 'reset role';
  insert into nt_res(step, ok, detail) values ('fixed overhead: reception refused', ok, coalesce(e, 'ALLOWED'));
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', owner_u::text, true);
  m0 := date_trunc('month', clinic_reception.business_day(now()))::date; m1 := (m0 + interval '1 month' - interval '1 day')::date; t := least(m1, clinic_reception.business_day(now()));
  execute 'set local role authenticated';
  perform public.clinic_finance_fixed_overhead('set', jsonb_build_object('month', to_char(m0, 'YYYY-MM'), 'amount', 300000, 'note', 'تجربة'));
  execute 'reset role';
  select * into r from clinic_finance.dept_net_month(m0) x where x.dept = 'center';
  expv := round(300000 * ((t - m0 + 1)::numeric / (m1 - m0 + 1)), 2);
  insert into nt_res(step, ok, detail) values ('fixed overhead: open month uses at least the pro-rated amount', r.overhead_total >= expv and (not r.provisional or r.overhead_total = greatest(r.overhead_total, expv)),
    r.overhead_total || ' ≥ ' || expv);
  insert into nt_res(step, ok, detail) values ('fixed overhead: audited', exists (select 1 from clinic_finance.audit where action = 'fixed_overhead_set' and detail->>'month' = to_char(m0, 'YYYY-MM')), '');
end $f$;

-- >>> rollback body >>>

drop function clinic_finance.dept_net_month(date);
drop function clinic_finance.order_direct_costs(uuid);
-- <<< rollback body <<<
select n, step, ok, detail from nt_res order by n;
select case when bool_and(ok) and count(*) = 12 then 'VERDICT: PASS' else 'VERDICT: FAIL' end || ' (' || count(*) filter (where ok) || '/' || count(*) || ')' verdict from nt_res;
rollback;
