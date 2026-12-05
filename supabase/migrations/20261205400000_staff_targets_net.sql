-- «التارجت بالصافي» — owner 2026-12-04 (via main chat 7): «الرقم دا من الصافي مش من الريفنيو» / «بعد كل المصروفات» / overhead
-- «علي الاقسام»; look approved «موافق الاقتراح» (docs/ui-references/mockups/hr-targets-net-b.html). PR B of the targets work
-- (PR A #1138 = the owner's numbers + the board look). Needs Finance's clinic_finance.dept_net_month (20261205380000, #1152).
-- راجعت قرارات المالك.
--
-- * public.staff_commitment_settings.money_basis ('net' default | 'revenue'): a server-side switch (no screen; back to revenue = one update).
-- * public.staff_metric_actual is rename-wrapped (the current body → public.staff_metric_actual_revenue, revoked from clients).
--   For the three per-person money metrics (reception_collected / nursing_revenue / cs_revenue) and money_basis = 'net':
--     person net = Σ over the calendar months the range touches of  revenue(person, month ∩ range) × net(D, month) / revenue(D, month)
--   where D = the metric's department and dept_net_month gives the department's revenue (the same metric SQL summed over the
--   department) and its net after performer fees, platform / referral cuts, supplies and its revenue share of the overhead.
--   revenue(D, month) = 0 → 0. Every other metric (counts, branch) is returned unchanged.
--   The department ratio is computed once per department and month per request (transaction-local setting), so the board / year
--   view does not recompute the ledger for every person.
--   Everything that reads staff_metric_actual follows: the card, the board, the incentives due, the reports centre.
-- * public.report_metric_meta is rename-wrapped: the three labels read «صافي الربح بعد المصاريف — …» while money_basis = 'net'.
-- * public.staff_net_breakdown(p_month): «إزاي بيتحسب» for the caller's department — the formula, provisional (month not closed);
--   reception gets the amounts of the caller's own share (revenue, performer fees, cuts, supplies, overhead, net); nursing and
--   customer service get percentages only (owner 2026-12-01: no money figures for them); managers (staff_targets_can_manage) get
--   the three departments' totals.
-- Targets are not touched here: the owner's money targets (PR A script) now apply to the net.
-- Rollback: supabase/rollbacks/20261205400000_staff_targets_net.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.dept_net_month(date)') is null then raise exception 'طبّق دالة الصافي بتاعة الحسابات (20261205380000) الأول'; end if;
  if to_regprocedure('public.staff_metric_actual(text,date,date,uuid)') is null or to_regprocedure('public.report_metric_meta(text)') is null
     or to_regprocedure('public.staff_targets_can_manage()') is null or to_regprocedure('public.staff_target_dept(uuid)') is null then
    raise exception 'طبّق التارجت والالتزام الأول'; end if;
  if to_regprocedure('public.staff_metric_actual_revenue(text,date,date,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table public.staff_commitment_settings add column money_basis text not null default 'net' check (money_basis in ('net', 'revenue'));

-- the department of a money metric
create function public.staff_money_dept(p_metric text) returns text language sql immutable as $$
  select case p_metric when 'reception_collected' then 'reception' when 'nursing_revenue' then 'nursing' when 'cs_revenue' then 'customer_service' end
$$;

-- net / revenue of a department for one calendar month, once per request
create function public.staff_net_ratio(p_dept text, p_month date) returns numeric
language plpgsql volatile security definer set search_path = pg_catalog, public as $$
declare k text := 'staff_net.r_' || p_dept || '_' || to_char(p_month, 'YYYYMM'); v text; r record; x numeric;
begin
  v := current_setting(k, true);
  if v is not null and v <> '' then return v::numeric; end if;
  select d.revenue, d.net into r from clinic_finance.dept_net_month(date_trunc('month', p_month)::date) d where d.dept = p_dept;
  x := case when coalesce(r.revenue, 0) = 0 then 0 else r.net / r.revenue end;
  perform set_config(k, x::text, true);
  return x;
end $$;

alter function public.staff_metric_actual(text, date, date, uuid) rename to staff_metric_actual_revenue;
revoke all on function public.staff_metric_actual_revenue(text, date, date, uuid) from public, anon, authenticated;
create function public.staff_metric_actual(p_metric text, p_from date, p_to date, p_admin uuid) returns numeric
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d text := public.staff_money_dept(p_metric); m date; v numeric := 0;
begin
  if d is null or p_from is null or p_to is null or p_to < p_from
     or (select money_basis from public.staff_commitment_settings where id) <> 'net' then
    return public.staff_metric_actual_revenue(p_metric, p_from, p_to, p_admin);
  end if;
  m := date_trunc('month', p_from)::date;
  while m <= p_to loop
    v := v + public.staff_metric_actual_revenue(p_metric, greatest(p_from, m), least(p_to, (m + interval '1 month' - interval '1 day')::date), p_admin)
             * public.staff_net_ratio(d, m);
    m := (m + interval '1 month')::date;
  end loop;
  return round(v, 2);
end $$;
revoke all on function public.staff_money_dept(text), public.staff_net_ratio(text, date), public.staff_metric_actual(text, date, date, uuid) from public, anon, authenticated;

alter function public.report_metric_meta(text) rename to report_metric_meta_before_net;
create function public.report_metric_meta(p_metric text) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.staff_money_dept(p_metric) is not null and b is not null
                   and (select money_basis from public.staff_commitment_settings where id) = 'net'
              then b || jsonb_build_object('label', 'صافي الربح بعد المصاريف — ' || (b->>'label'), 'net', true)
              else b end
    from (select public.report_metric_meta_before_net(p_metric) b) x
$$;
revoke all on function public.report_metric_meta(text) from public, anon;
grant execute on function public.report_metric_meta(text) to authenticated;

-- «إزاي بيتحسب»
create function public.staff_net_breakdown(p_month date default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); m0 date := date_trunc('month', coalesce(p_month, (now() at time zone 'Africa/Cairo')::date))::date;
  dep text; rows jsonb; r record; mine numeric; share numeric; mgr boolean;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  mgr := public.staff_targets_can_manage();
  dep := public.staff_target_dept(me);
  select coalesce(jsonb_agg(to_jsonb(d) order by d.dept), '[]'::jsonb) into rows from clinic_finance.dept_net_month(m0) d;
  if mgr then
    return jsonb_build_object('month', m0, 'basis', (select money_basis from public.staff_commitment_settings where id), 'scope', 'all',
      'provisional', coalesce((select bool_or((x->>'provisional')::boolean) from jsonb_array_elements(rows) x), true),
      'depts', (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements(rows) x where x->>'dept' <> 'center'));
  end if;
  if dep is null then raise exception 'التفاصيل دي للاستقبال والتمريض وخدمة العملاء' using errcode = '42501'; end if;
  select * into r from jsonb_to_record((select x from jsonb_array_elements(rows) x where x->>'dept' = dep))
    as t(revenue numeric, performer_fees numeric, cuts numeric, supplies numeric, overhead_share numeric, net numeric, provisional boolean);
  mine := public.staff_metric_actual_revenue(case dep when 'reception' then 'reception_collected' when 'nursing' then 'nursing_revenue' else 'cs_revenue' end,
            m0, least((m0 + interval '1 month' - interval '1 day')::date, (now() at time zone 'Africa/Cairo')::date), me);
  share := case when coalesce(r.revenue, 0) = 0 then 0 else mine / r.revenue end;
  if dep = 'reception' then
    return jsonb_build_object('month', m0, 'dept', dep, 'scope', 'mine', 'amounts', true, 'provisional', coalesce(r.provisional, true),
      'revenue', round(mine, 2), 'performer_fees', round(coalesce(r.performer_fees, 0) * share, 2), 'cuts', round(coalesce(r.cuts, 0) * share, 2),
      'supplies', round(coalesce(r.supplies, 0) * share, 2), 'overhead_share', round(coalesce(r.overhead_share, 0) * share, 2),
      'net', round(coalesce(r.net, 0) * share, 2));
  end if;
  return jsonb_build_object('month', m0, 'dept', dep, 'scope', 'mine', 'amounts', false, 'provisional', coalesce(r.provisional, true),
    'net_pct_of_revenue', case when coalesce(r.revenue, 0) = 0 then null else round(100 * r.net / r.revenue, 1) end);
end $$;
revoke all on function public.staff_net_breakdown(date) from public, anon;
grant execute on function public.staff_net_breakdown(date) to authenticated;

commit;
