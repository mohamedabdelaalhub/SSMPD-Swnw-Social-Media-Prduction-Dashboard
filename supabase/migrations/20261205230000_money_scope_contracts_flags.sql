-- «فصل الأرقام المالية» PR4 — contracts / inventory cost / HR + price-list flags. Owner 2026-12-01, answers 4 and 5:
--   4) «مسؤول العقود: النسب بس» — the contract manager keeps every screen, entity, contract, percentage, referral and count, but
--      no longer RECEIVES clinic money (documented revenue, cashback due, net after cashback, partner collections, settlement
--      amounts). Only money_scope() = 'all' (super_admin / GM / FM / accountant, primary OR extra role) still gets them.
--   5) «الأرقام بتمشي مع دور الحسابات مش مع العلامات» — the store manager / storekeeper flag (inventory can_manage), has_hr_access
--      and has_price_lists_access no longer bring money with them: amounts follow money_scope() only.
-- Rename-wrap only (live bodies kept untouched as <name>_before_money_scope); server-side calls (no logged-in admin) unchanged.
--   1) public.contract_entity_financial_rows(uuid) / public.contracting_entities_overview(): same columns, the money columns are
--      NULL for money_scope() <> 'all' (contracting_entities_overview_categories is an invoker over overview(): it follows).
--   2) public.contracting_create_settlement(uuid, date): the settlement is still created (button stays); its amounts are not
--      echoed back to money_scope() <> 'all'.
--   3) contracting_partner_transactions / contracting_settlements: direct SELECT only for money_scope() = 'all' (the original
--      permissive SELECT policies are kept in public.money_scope_contracts_saved and AND-ed with the scope). Everyone who could
--      read them before reads them through public.contracting_hub_rows(source, entity): same rows, amounts only for 'all'.
--   4) public.inventory_workspace_snapshot: cost is stripped for everyone who is not a cost viewer (clinic_reception.can_see_cost)
--      — the can_manage (store manager / storekeeper / contract manager on a store) exemption is dropped for average / highest /
--      movement cost, profit, invoice totals and stock cost. Kept for a store manager: the item card's own inputs (reference
--      purchase price; the markup is a percentage) — the item form sends them back on save. can_see_cost = can_see_cost() only.
--   5) HR (clinic_people.manage via has_hr_access) and price lists (clinic_prices.manage via has_price_lists_access): every
--      existing jsonb READ RPC in the list below strips money keys for a flag holder whose money_scope() <> 'all'. An employee's own
--      data (not a manager) is untouched (owner answer 6). Today: has_hr_access = one FM account (scope 'all'), price lists = none.
-- Rollback: supabase/rollbacks/20261205230000_money_scope_contracts_flags.rollback.sql
-- Live dry-run (rolled back): tests/money-scope-contracts-flags-live-rollback.sql
begin;

do $$ begin
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق PR1 (20261201140000) الأول'; end if;
  if to_regprocedure('public.contract_entity_financial_rows_before_money_scope(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.inventory_snapshot_full(uuid)') is null then raise exception 'طبّق إخفاء التكلفة (20261128140000) الأول'; end if;
end $$;

create table public.money_scope_contracts_saved(kind text not null, name text not null, def text, primary key(kind, name));
alter table public.money_scope_contracts_saved enable row level security;
revoke all on table public.money_scope_contracts_saved from public, anon, authenticated;

-- money keys: numbers (or numeric strings) whose key matches p_pat and is not a count / percent / id / date
create function public.money_strip_keys(j jsonb, p_pat text) returns jsonb
language sql immutable set search_path = pg_catalog as $$
  select case jsonb_typeof(j)
    when 'object' then coalesce((select jsonb_object_agg(e.key, public.money_strip_keys(e.value, p_pat)) from jsonb_each(j) e
      where not (e.key ~* p_pat
                 and e.key !~* '(^|_)(days?|hours?|minutes?|months?|count|counts|percent|pct|no|number|id|date|at|qty|quantity|units?)($|_)'
                 and (jsonb_typeof(e.value) = 'number' or (jsonb_typeof(e.value) = 'string' and e.value #>> '{}' ~ '^-?[0-9]+(\.[0-9]+)?$')))), '{}'::jsonb)
    when 'array' then coalesce((select jsonb_agg(public.money_strip_keys(a.v, p_pat) order by a.n) from jsonb_array_elements(j) with ordinality a(v, n)), '[]'::jsonb)
    else j end
$$;
revoke all on function public.money_strip_keys(jsonb, text) from public, anon;
grant execute on function public.money_strip_keys(jsonb, text) to authenticated, service_role;

-- execute grants of a function (except public / anon) → a new function
create function pg_temp.copy_exec(p_from oid, p_to regprocedure) returns void language plpgsql as $$
declare g text;
begin
  execute format('revoke all on function %s from public, anon', p_to);
  for g in select distinct r.rolname from pg_proc p, aclexplode(p.proacl) a join pg_roles r on r.oid = a.grantee
            where p.oid = p_from and a.privilege_type = 'EXECUTE' and r.rolname not in ('anon') loop
    execute format('grant execute on function %s to %I', p_to, g);
  end loop;
  if not exists (select 1 from pg_proc where oid = p_from and proacl is not null) then
    execute format('grant execute on function %s to authenticated', p_to);   -- default ACL (public) → authenticated only
  end if;
end $$;

-- 1) contracts: table functions, money columns NULL for money_scope() <> 'all'
do $c$
declare f text; o oid; res text; args text; ident text; cols text; nin int; vol text;
begin
  foreach f in array array['contract_entity_financial_rows', 'contracting_entities_overview'] loop
    select p.oid into o from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = f;
    if o is null then raise exception '% مش موجودة', f; end if;
    res := pg_get_function_result(o); args := pg_get_function_arguments(o); ident := (select oidvectortypes(p.proargtypes) from pg_proc p where p.oid = o);
    select p.pronargs, case p.provolatile when 'i' then 'stable' when 's' then 'stable' else 'volatile' end into nin, vol from pg_proc p where p.oid = o;
    select string_agg(case when u.nm in ('documented_revenue', 'cashback_due', 'net_after_cashback')
                           then format('case when public.my_admin_id() is null or public.money_scope() = ''all'' then r.%1$I end', u.nm)
                           else format('r.%I', u.nm) end, ', ' order by u.ord)
      into cols
      from pg_proc p, unnest(p.proargnames, p.proargmodes::text[]) with ordinality u(nm, md, ord)
     where p.oid = o and u.md in ('t', 'o');
    if cols is null or cols !~ 'money_scope' then raise exception '% — أعمدة غير متوقعة: %', f, res; end if;
    insert into public.money_scope_contracts_saved values ('table_fn', f, ident);
    execute format('alter function public.%I(%s) rename to %I', f, ident, f || '_before_money_scope');
    execute format('create function public.%I(%s) returns %s language sql %s security definer set search_path = pg_catalog, public as $w$ select %s from public.%I(%s) r $w$',
                   f, args, res, vol, cols, f || '_before_money_scope',
                   coalesce((select string_agg('$' || i, ', ') from generate_series(1, nin) i), ''));
    perform pg_temp.copy_exec(o, format('public.%I(%s)', f, ident)::regprocedure);
    execute format('revoke all on function public.%I(%s) from public, anon, authenticated', f || '_before_money_scope', ident);
  end loop;
end $c$;

-- 2) settlement creation: amounts not echoed back to money_scope() <> 'all'
do $s$
declare o oid := to_regprocedure('public.contracting_create_settlement(uuid,date)');
begin
  if o is null then raise exception 'contracting_create_settlement مش موجودة'; end if;
  if (select prorettype from pg_proc where oid = o) <> 'jsonb'::regtype then raise exception 'contracting_create_settlement مش jsonb'; end if;
  insert into public.money_scope_contracts_saved values ('jsonb_fn', 'contracting_create_settlement', 'uuid, date');
  alter function public.contracting_create_settlement(uuid, date) rename to contracting_create_settlement_before_money_scope;
  create function public.contracting_create_settlement(p_entity uuid, p_month date default null) returns jsonb
  language plpgsql security definer set search_path = pg_catalog, public as $w$
  declare r jsonb := public.contracting_create_settlement_before_money_scope(p_entity, p_month);
  begin
    if public.my_admin_id() is not null and public.money_scope() <> 'all' then
      r := public.money_strip_keys(r, '(amount|revenue|incentive|adjustment|total|paid)');
      if jsonb_typeof(r) = 'object' then r := r || jsonb_build_object('money_hidden', true); end if;
    end if;
    return r;
  end $w$;
  perform pg_temp.copy_exec(o, 'public.contracting_create_settlement(uuid,date)'::regprocedure);
  revoke all on function public.contracting_create_settlement_before_money_scope(uuid, date) from public, anon, authenticated;
end $s$;

-- 3) partner collections / settlements: direct SELECT for 'all' only; reads go through contracting_hub_rows
do $p$
declare r record;
begin
  if exists (select 1 from pg_policy where polrelid in ('public.contracting_partner_transactions'::regclass, 'public.contracting_settlements'::regclass)
              and polcmd = '*' and polpermissive) then   -- a RESTRICTIVE one (instinct_ai_block) only narrows: fine
    raise exception 'فيه سياسة FOR ALL (permissive) على جداول الشراكة — راجعها قبل التطبيق';
  end if;
  for r in select c.relname, p.polname, pg_get_expr(p.polqual, p.polrelid) q from pg_policy p join pg_class c on c.oid = p.polrelid
            where p.polrelid in ('public.contracting_partner_transactions'::regclass, 'public.contracting_settlements'::regclass)
              and p.polcmd = 'r' and p.polpermissive loop
    insert into public.money_scope_contracts_saved values ('select_policy', r.relname || '.' || r.polname, r.q);
    execute format('alter policy %I on public.%I using ((%s) and (public.my_admin_id() is null or public.money_scope() = ''all''))', r.polname, r.relname, r.q);
  end loop;
end $p$;

create function public.contracting_hub_rows(p_source text, p_entity uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare see boolean := public.money_scope() = 'all'; rows jsonb;
begin
  -- the same readers as the contracting tables' policy (contracting_security_select, 20261027202352)
  if not ((public.is_controlled_finance() and public.finance_module_allowed('contracting_entities', 'view'))
          or (not public.is_controlled_finance() and (public.has_role('contract_manager') or public.has_role('general_manager') or public.has_role('super_admin')))) then
    raise exception 'ليس لديك صلاحية' using errcode = '42501';
  end if;
  if p_source = 'transactions' then
    select coalesce(jsonb_agg(to_jsonb(t) order by t.transaction_date desc, t.created_at desc), '[]') into rows
      from public.contracting_partner_transactions t where t.entity_id = p_entity;
  elsif p_source = 'settlements' then
    select coalesce(jsonb_agg(to_jsonb(s) order by s.period_end desc), '[]') into rows
      from public.contracting_settlements s where s.entity_id = p_entity;
  else raise exception 'مصدر غير معروف' using errcode = '22023';
  end if;
  if not see then rows := public.money_strip_keys(rows, '(amount|revenue|incentive|adjustment|total|paid)'); end if;
  return jsonb_build_object('rows', rows, 'money_hidden', not see);
end $$;
revoke all on function public.contracting_hub_rows(text, uuid) from public, anon;
grant execute on function public.contracting_hub_rows(text, uuid) to authenticated;

-- 4) inventory: cost for cost viewers only (store-manager exemption dropped)
insert into public.money_scope_contracts_saved values ('inventory_wrapper', 'inventory_workspace_snapshot', pg_get_functiondef('public.inventory_workspace_snapshot(uuid)'::regprocedure));
create or replace function public.inventory_workspace_snapshot(p_location uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := clinic_reception.inventory_snapshot_full(p_location); see boolean := clinic_reception.can_see_cost();
begin
  if jsonb_typeof(r) <> 'object' then return r; end if;
  if not see then
    r := clinic_reception.strip_cost(r, array['unit_cost', 'profit_amount', 'requested_unit_cost', 'package_cost', 'current_average_cost',
                                             'highest_purchase_cost', 'cost', 'total_cost', 'stock_cost', 'purchase_price', 'invoice_total',
                                             'effective_margin', 'margin', 'profit', 'below_cost']
                                       -- the item card's own inputs (reference purchase price) stay for a store manager: the item form
                                       -- sends them back on save, so hiding them would wipe the saved value
                                       || case when coalesce((r->>'can_manage')::boolean, false) then array[]::text[] else array['reference_purchase_price'] end);
  end if;
  return r || jsonb_build_object('can_see_cost', see, 'money_hidden', not see);
end $$;
revoke all on function public.inventory_workspace_snapshot(uuid) from public, anon;
grant execute on function public.inventory_workspace_snapshot(uuid) to authenticated;

-- 5) HR / price-list flags: money follows money_scope(), not the flag (employee self-data untouched)
do $f$
declare f text; o oid; args text; ident text; nin int; vol text; cond text; n int := 0;
  -- read RPCs only: commands / prepare / save / helpers (hr_custody_outstanding feeds the settlement) keep their amounts so no
  -- server computation can ever read a stripped value.
  hr text[] := array['hr_workspace', 'hr_payroll_workspace', 'hr_insurance_workspace', 'hr_custody_workspace', 'hr_tax_workspace',
                     'hr_offboarding_workspace', 'hr_jobs', 'hr_job_band'];
  pl text[] := array['price_lists_workspace', 'price_lists_preview', 'price_import_workspace'];
begin
  for f, o in select p.proname, p.oid from pg_proc p join pg_namespace s on s.oid = p.pronamespace
               where s.nspname = 'public' and p.proname = any(hr || pl) and p.prorettype = 'jsonb'::regtype and p.prokind = 'f'
               order by p.proname, p.oid loop
    args := pg_get_function_arguments(o); ident := (select oidvectortypes(p.proargtypes) from pg_proc p where p.oid = o);
    select p.pronargs, case p.provolatile when 'v' then 'volatile' else 'stable' end into nin, vol from pg_proc p where p.oid = o;
    cond := case when f = any(pl) then 'clinic_prices.manage()' else 'clinic_people.manage()' end;
    insert into public.money_scope_contracts_saved values ('flag_fn', f || '(' || ident || ')', ident);
    execute format('alter function public.%I(%s) rename to %I', f, ident, f || '_before_money_scope');
    execute format($w$create function public.%I(%s) returns jsonb language plpgsql %s security definer set search_path = pg_catalog, public as $b$
      declare r jsonb := public.%I(%s);
      begin
        if public.my_admin_id() is not null and public.money_scope() <> 'all' and %s then
          r := public.money_strip_keys(r, %L);
          if jsonb_typeof(r) = 'object' then r := r || jsonb_build_object('money_hidden', true); end if;
        end if;
        return r;
      end $b$ $w$, f, args, vol, f || '_before_money_scope',
      coalesce((select string_agg('$' || i, ', ') from generate_series(1, nin) i), ''), cond,
      '(salar|wage|pay|amount|total|net|gross|deduct|allowance|bonus|incentive|commission|tax|insurance|premium|price|cost|fee|due|balance|advance|loan|penalt|fine|value|hourly|daily_rate|markup|margin|profit|band_min|band_max)');
    perform pg_temp.copy_exec(o, format('public.%I(%s)', f, ident)::regprocedure);
    execute format('revoke all on function public.%I(%s) from public, anon, authenticated', f || '_before_money_scope', ident);
    n := n + 1;
  end loop;
  raise notice 'flag wrappers: %', n;
end $f$;

drop function pg_temp.copy_exec(oid, regprocedure);
commit;
