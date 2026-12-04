-- Live dry-run for 20261205230000_money_scope_contracts_flags.sql («فصل الأرقام المالية» PR4). ONE transaction ending in ROLLBACK,
-- run as postgres AFTER PR1 (20261201140000) is applied (or applied first inside the same transaction). Nothing is kept: the
-- settlement it creates, the policies and the functions all roll back. The migration body is copied verbatim between the markers
-- (tests/money-scope-contracts-flags-sql.cjs checks it).
-- Real accounts (primary role; finance roles = super_admin / general_manager / financial_manager / accountant):
--   contract_manager (no extra finance role), general_manager, accountant, financial_manager, an account with has_hr_access,
--   up to 2 accounts with an EXTRA finance role, and every active account that manages a store without a finance role
--   (inventory snapshot can_manage = true, can_see_cost = false) — at most 3.
-- Real data: the contracting entity with the most financial rows, its partner collections / settlements, the store snapshot.
-- Expected:
--   contract manager: overview + entity rows identical except documented_revenue / cashback_due / net_after_cashback = NULL;
--     no direct row of partner collections / settlements; contracting_hub_rows = the same number of rows, no amount key;
--     a settlement can still be created and carries no amount (money_hidden = true);
--   GM / accountant / FM / extra finance role: overview, entity rows and store snapshot identical (snapshot + money_hidden false),
--     direct reads unchanged, hub rows with amounts, the settlement with its amounts;
--   store managers without a finance role: no average / highest / movement cost, profit or invoice total left in the snapshot;
--   the has_hr_access FM: hr_payroll_workspace identical; GM: price_lists_workspace identical; wrappers callable, originals not.
begin;
savepoint ms_guard;
select set_config('ms_live.in_txn', 'yes', true);
create temp table ms_res(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table ms_calls(phase text, who text, call text, status text, val jsonb);
create temp table ms_people(label text, admin_id uuid, user_id uuid, kind text);
create or replace function pg_temp.ms_as(p_user uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
do $p$
declare fin text[] := array['super_admin', 'general_manager', 'financial_manager', 'accountant']; r record; ent uuid; s jsonb; n int := 0;
begin
  if current_setting('ms_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق PR1 (20261201140000) الأول أو جوه نفس الترانزاكشن'; end if;
  select f.entity_id into ent from public.contract_entity_financial_rows(null) f group by f.entity_id order by count(*) desc limit 1;
  if ent is null then select id into ent from public.contracting_entities order by created_at limit 1; end if;
  perform set_config('ms_live.ent', coalesce(ent::text, ''), true);
  for r in select * from (values ('contract_manager', 'cm'), ('general_manager', 'all'), ('accountant', 'all'), ('financial_manager', 'all')) v(role, kind) loop
    insert into ms_people select r.role, a.id, a.user_id, r.kind from public.admins a
     where a.active and a.user_id is not null and a.role = r.role
       and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin) and x.role <> r.role)
     order by a.created_at limit 1;
  end loop;
  -- no contract manager without a finance role on the server: borrow an active non-finance account and make it a contract manager
  -- inside this transaction only (rolled back with everything else)
  if not exists (select 1 from ms_people where kind = 'cm') then
    select a.id, a.user_id, a.role into r from public.admins a
     where a.active and a.user_id is not null and a.role <> all(fin) and a.role not in ('reception', 'contract_manager')
       and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin || array['reception']))
     order by a.created_at limit 1;
    if r.id is not null then
      -- guard_admin_changes() lets only a super admin change a role: act as the first active primary super admin for this one update
      perform set_config('request.jwt.claim.sub', (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1)::text, true);
      perform set_config('request.jwt.claims', json_build_object('sub', (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1), 'role', 'authenticated')::text, true);
      update public.admins set role = 'contract_manager' where id = r.id;
      perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claims', '', true);
      insert into ms_people values ('contract_manager', r.id, r.user_id, 'cm');
      insert into ms_res(step, who, expected, actual, ok) values ('fixture contract manager', r.role || ' → contract_manager (in this transaction)', 'used because no real one exists', r.id::text, true);
    end if;
  end if;
  insert into ms_people select 'has_hr_access (' || a.role || ')', a.id, a.user_id, case when a.role = any(fin) then 'hr_all' else 'hr_none' end
    from public.admins a where a.active and a.user_id is not null and a.has_hr_access order by a.created_at limit 2;
  insert into ms_people select 'extra finance role (' || a.role || ' + ' || x.role || ')', a.id, a.user_id, 'all' from public.admin_extra_roles x join public.admins a on a.id = x.admin_id
   where a.active and a.user_id is not null and x.role = any(fin) and a.role <> all(fin) limit 2;
  -- store managers without a finance role (before the migration: can_manage = true)
  for r in select a.id, a.user_id, a.role from public.admins a where a.active and a.user_id is not null and a.role <> all(fin)
            and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin)) order by a.created_at loop
    exit when n >= 3;
    begin
      perform pg_temp.ms_as(r.user_id); s := public.inventory_workspace_snapshot(null); execute 'reset role';
    exception when others then execute 'reset role'; s := null; end;
    if coalesce((s ->> 'can_manage')::boolean, false) then
      insert into ms_people values ('store manager (' || r.role || ')', r.id, r.user_id, 'store'); n := n + 1;
    end if;
  end loop;
  insert into ms_res(step, who, expected, actual, ok) values
    ('fixture entity', coalesce(ent::text, 'none'), 'a contracting entity', coalesce(ent::text, 'none'), ent is not null),
    ('accounts', (select string_agg(label, ', ') from ms_people), 'contract manager + one finance account at least', (select count(*)::text from ms_people),
     exists (select 1 from ms_people where kind = 'cm') and exists (select 1 from ms_people where kind = 'all'));
end
$p$;
create or replace function pg_temp.ms_probe(p_phase text) returns void language plpgsql as $probe$
declare p record; c text; v jsonb; st text; ent uuid := nullif(current_setting('ms_live.ent', true), '')::uuid;
  calls text[] := array['overview', 'entity_rows', 'tx_direct', 'st_direct', 'hub_tx', 'hub_st', 'inventory', 'hr_payroll', 'price_lists'];
begin
  for p in select * from ms_people loop
    foreach c in array calls loop
      continue when c in ('hub_tx', 'hub_st') and p_phase = 'before';
      continue when c = 'hr_payroll' and p.kind not like 'hr%';
      continue when c = 'price_lists' and p.label <> 'general_manager';
      continue when c in ('overview', 'entity_rows', 'tx_direct', 'st_direct', 'hub_tx', 'hub_st') and p.kind not in ('cm', 'all');
      st := 'ok'; v := null;
      begin
        perform pg_temp.ms_as(p.user_id);
        if c = 'overview' then select coalesce(jsonb_agg(to_jsonb(o) order by o.entity_id), '[]') into v from public.contracting_entities_overview_categories() o;
        elsif c = 'entity_rows' then select coalesce(jsonb_agg(to_jsonb(f) order by f.patient_id, f.contract_id), '[]') into v from public.contract_entity_financial_rows(ent) f;
        elsif c = 'tx_direct' then select to_jsonb(count(*)) into v from public.contracting_partner_transactions;
        elsif c = 'st_direct' then select to_jsonb(count(*)) into v from public.contracting_settlements;
        elsif c = 'hub_tx' then v := public.contracting_hub_rows('transactions', ent);
        elsif c = 'hub_st' then v := public.contracting_hub_rows('settlements', ent);
        elsif c = 'inventory' then v := public.inventory_workspace_snapshot(null);
        elsif c = 'hr_payroll' then v := public.hr_payroll_workspace(date_trunc('month', now())::date);
        else v := public.price_lists_workspace(); end if;
        execute 'reset role';
      exception when others then st := 'error ' || sqlstate; v := to_jsonb(left(sqlerrm, 100));
      end;
      execute 'reset role';
      insert into ms_calls values (p_phase, p.label, c, st, v);
    end loop;
  end loop;
end
$probe$;
select pg_temp.ms_probe('before');
-- >>> body >>>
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
-- <<< body <<<
select pg_temp.ms_probe('after');

create or replace function pg_temp.ms_money_keys(j jsonb) returns text language sql as $$
  select string_agg(distinct kv ->> 'key', ', ') from jsonb_path_query(j, 'strict $.**') o, jsonb_path_query(o, '$.keyvalue()') kv
   where jsonb_typeof(o) = 'object' and jsonb_typeof(kv -> 'value') = 'number' and (kv ->> 'key') ~* '(amount|revenue|incentive|adjustment|paid|cashback_due|net_after)'
$$;
create or replace function pg_temp.ms_cost_keys(j jsonb) returns text language sql as $$
  select string_agg(distinct kv ->> 'key', ', ') from jsonb_path_query(j, 'strict $.**') o, jsonb_path_query(o, '$.keyvalue()') kv
   where jsonb_typeof(o) = 'object' and (kv ->> 'key') in ('unit_cost', 'profit_amount', 'requested_unit_cost', 'package_cost', 'current_average_cost',
         'highest_purchase_cost', 'cost', 'total_cost', 'stock_cost', 'purchase_price', 'invoice_total', 'effective_margin', 'margin', 'profit', 'below_cost')
$$;
create or replace function pg_temp.ms_null_money(j jsonb) returns jsonb language sql as $$
  select coalesce(jsonb_agg(e || jsonb_build_object('documented_revenue', null, 'cashback_due', null) || case when e ? 'net_after_cashback' then jsonb_build_object('net_after_cashback', null) else '{}' end), '[]')
    from jsonb_array_elements(j) e
$$;

insert into ms_res(step, who, expected, actual, ok)
select a.call, a.who,
  case when p.kind in ('all', 'hr_all') or a.call in ('price_lists') then 'identical to before'
       when a.call in ('overview', 'entity_rows') then 'identical except money columns NULL'
       when a.call in ('tx_direct', 'st_direct') then '0 direct rows'
       when a.call = 'inventory' then 'no cost key left'
       else 'review' end,
  a.status || ' ' || left(coalesce(a.val::text, ''), 120) || coalesce(' | before: ' || left(b.val::text, 60), ''),
  case when a.call = 'inventory' and p.kind in ('all', 'hr_all') then a.status = b.status and (a.status <> 'ok' or a.val - 'money_hidden' = b.val)
       when a.call = 'inventory' then (a.status <> 'ok' and a.status = b.status) or (a.status = 'ok' and pg_temp.ms_cost_keys(a.val) is null and a.val -> 'can_see_cost' = 'false'::jsonb)
       when p.kind in ('all', 'hr_all') or a.call = 'price_lists' then a.status = b.status and a.val = b.val
       when p.kind = 'hr_none' and a.call = 'hr_payroll' then a.status = b.status
       when a.call in ('overview', 'entity_rows') then a.status = 'ok' and a.val = pg_temp.ms_null_money(b.val)
       when a.call in ('tx_direct', 'st_direct') then a.status = 'ok' and a.val = '0'::jsonb
       else true end
  from ms_calls a join ms_people p on p.label = a.who join ms_calls b on b.who = a.who and b.call = a.call and b.phase = 'before'
 where a.phase = 'after';
-- hub rows: same number as the GM's direct rows; amounts only for finance roles
insert into ms_res(step, who, expected, actual, ok)
select a.call, a.who, case when p.kind = 'cm' then 'rows = finance direct rows, no amount, money_hidden' else 'rows with amounts, money_hidden false (or refused: no contracting access before either)' end,
  a.status || ' rows:' || coalesce(jsonb_array_length(a.val -> 'rows')::text, '-') || ' money keys:' || coalesce(pg_temp.ms_money_keys(a.val -> 'rows'), 'none'),
  case when p.kind = 'cm' then a.status = 'ok' and a.val -> 'money_hidden' = 'true'::jsonb and pg_temp.ms_money_keys(a.val -> 'rows') is null
       -- a finance account without the contracting module: refused, as its direct read returned nothing before
       when a.status = 'error 42501' then coalesce((select (b.val)::int from ms_calls b where b.phase = 'before' and b.who = a.who
              and b.call = case when a.call = 'hub_tx' then 'tx_direct' else 'st_direct' end), 0) = 0
       else a.status = 'ok' and a.val -> 'money_hidden' = 'false'::jsonb end
  from ms_calls a join ms_people p on p.label = a.who where a.phase = 'after' and a.call in ('hub_tx', 'hub_st');
insert into ms_res(step, who, expected, actual, ok)
select 'hub rows count = direct rows (entity)', a.who || ' / ' || a.call, (select count(*)::text from public.contracting_partner_transactions t where t.entity_id = nullif(current_setting('ms_live.ent', true), '')::uuid) || ' / ' ||
       (select count(*)::text from public.contracting_settlements s where s.entity_id = nullif(current_setting('ms_live.ent', true), '')::uuid),
  jsonb_array_length(a.val -> 'rows')::text,
  jsonb_array_length(a.val -> 'rows') = case when a.call = 'hub_tx' then (select count(*) from public.contracting_partner_transactions t where t.entity_id = nullif(current_setting('ms_live.ent', true), '')::uuid)
                                             else (select count(*) from public.contracting_settlements s where s.entity_id = nullif(current_setting('ms_live.ent', true), '')::uuid) end
  from ms_calls a where a.phase = 'after' and a.call in ('hub_tx', 'hub_st') and a.status = 'ok' and a.who = 'contract_manager';
-- settlement creation (inside this transaction only), this month, contract manager then GM
do $s$
declare p record; v jsonb; st text; ent uuid := nullif(current_setting('ms_live.ent', true), '')::uuid;
begin
  for p in select * from ms_people where label in ('contract_manager', 'general_manager') order by label desc loop
    st := 'ok';
    begin
      perform pg_temp.ms_as(p.user_id); v := public.contracting_create_settlement(ent, null); execute 'reset role';
    exception when others then execute 'reset role'; st := 'error ' || sqlstate; v := to_jsonb(left(sqlerrm, 100)); end;
    insert into ms_calls values ('after', p.label, 'settlement', st, v);
  end loop;
end $s$;

insert into ms_res(step, who, expected, actual, ok)
select 'settlement', a.who, case when a.who = 'contract_manager' then 'created, no amount, money_hidden' else 'created with amounts' end,
  a.status || ' ' || left(coalesce(a.val::text, ''), 140),
  a.status = 'ok' and a.val ? 'id' and case when a.who = 'contract_manager' then a.val -> 'money_hidden' = 'true'::jsonb and pg_temp.ms_money_keys(a.val) is null
                                             else a.val ? 'incentive_amount' end
  from ms_calls a where a.phase = 'after' and a.call = 'settlement';
insert into ms_res(step, who, expected, actual, ok)
select 'grants', f, 'wrapper callable by authenticated, original not',
  has_function_privilege('authenticated', f, 'execute')::text || ' / ' || coalesce(has_function_privilege('authenticated', replace(f, '(', '_before_money_scope('), 'execute')::text, 'n/a'),
  has_function_privilege('authenticated', f, 'execute') and not coalesce(has_function_privilege('authenticated', replace(f, '(', '_before_money_scope('), 'execute'), false)
  from unnest(array['public.contract_entity_financial_rows(uuid)', 'public.contracting_entities_overview()', 'public.contracting_create_settlement(uuid,date)']) f;
insert into ms_res(step, who, expected, actual, ok)
select 'flag wrappers (info)', 'HR / price lists', 'read RPCs wrapped', string_agg(name, ', '), true from public.money_scope_contracts_saved where kind = 'flag_fn';
insert into ms_res(step, who, expected, actual, ok)
select 'store managers losing cost (info)', who, 'cost no longer sent', coalesce(pg_temp.ms_cost_keys(b.val), 'none before'), true
  from ms_calls b where b.phase = 'before' and b.call = 'inventory' and b.who like 'store manager%';
insert into ms_res(step, who, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', 'all ok', count(*) filter (where not coalesce(ok, false)) || ' failed', bool_and(coalesce(ok, false)) from ms_res;
select n, step, who, expected, actual, ok from ms_res order by coalesce(ok, false), n;
rollback;
