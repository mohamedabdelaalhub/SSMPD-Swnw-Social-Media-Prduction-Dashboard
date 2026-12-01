-- Live dry-run for 20261201130000_inventory_cost_columns_lock.sql. ONE transaction ending in ROLLBACK, run as postgres.
-- Nothing is kept. Applies the migration body itself (copied below between the markers; tests/inventory-cost-lock-sql.cjs
-- checks it is byte-identical to the migration).
--   Step 1  prints the CURRENT ACL of every public.inventory_* object + RLS flag  → save as
--           security_backups/20261201_inventory_acl_before.txt (needed for an exact rollback).
--   Step 2  for one real active account of every role (primary or extra role) + every non-finance store-staff account,
--           BEFORE the lock: each inventory RPC the screens call (ok / error + result fingerprint), a direct
--           `select id` and a direct `select unit_cost` on inventory_lots.
--   Step 3  applies the lock.
--   Step 4  AFTER: the same calls. Expected: every RPC result unchanged for every role (same ok/error, same keys, same
--           fingerprint), direct `select id` unchanged, direct `select unit_cost` / markup / package_cost refused
--           (42501) for every authenticated account, anon refused on every inventory table, RLS on everywhere.
-- Output: one row per check with ok = true/false; the last row is the overall verdict.
begin;
savepoint inv_lock_guard;
select set_config('inv_lock.in_txn', 'yes', true);

-- ---------- step 1: ACL before ----------
create temp table inv_acl_before as
select c.relname as object, c.relkind::text as kind, c.relrowsecurity as rls, coalesce(c.relacl::text, '(default)') as table_acl,
       (select string_agg(a.attname || '=' || a.attacl::text, '; ' order by a.attnum) from pg_attribute a
         where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped and a.attacl is not null) as column_acl
  from pg_class c join pg_namespace s on s.oid = c.relnamespace
 where s.nspname = 'public' and c.relname like 'inventory\_%' and c.relkind in ('r', 'p', 'v', 'm');
select 'ACL BEFORE — save as security_backups/20261201_inventory_acl_before.txt' as note, * from inv_acl_before order by object;

create temp table inv_lock(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table inv_calls(phase text, who text, call text, status text, fingerprint text);
create temp table inv_people as
with roles(role) as (values ('super_admin'), ('general_manager'), ('financial_manager'), ('accountant'), ('reception'),
  ('customer_service'), ('nursing'), ('head_nursing'), ('sono_doctor'), ('doctor_assistant'), ('page_manager'), ('designer'),
  ('approver'), ('contract_manager'))
select distinct on (r.role) r.role as label, a.id as admin_id, a.user_id
  from roles r join public.admins a on a.active and a.user_id is not null
   and (a.role = r.role or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = r.role))
 order by r.role, (a.role = r.role) desc, a.created_at;
insert into inv_people
select distinct on (a.id) 'store staff (' || a.role || ')', a.id, a.user_id
  from public.inventory_location_staff s join public.admins a on a.id = s.admin_id and a.active and a.user_id is not null
 where a.role not in ('super_admin', 'general_manager', 'financial_manager', 'accountant')
   and not exists (select 1 from inv_people p where p.admin_id = a.id)
 limit 5;
insert into inv_lock(step, who, expected, actual, ok)
select 'test accounts', string_agg(label, ', ' order by label), 'one account per role found', count(*)::text || ' accounts', count(*) >= 8 from inv_people;

-- ---------- the probe (runs as each account) ----------
create or replace function pg_temp.inv_probe(p_phase text) returns void language plpgsql as $probe$
declare p record; c text; r jsonb; st text; fp text; n bigint;
  calls text[] := array['inventory_snapshot', 'inventory_workspace_snapshot', 'inventory_supply_snapshot', 'inventory_supply_my_access',
                        'direct select id from inventory_lots', 'direct select unit_cost from inventory_lots',
                        'direct select markup_percent from inventory_items', 'direct select package_cost from inventory_request_lines'];
begin
  for p in select * from inv_people order by label loop
    foreach c in array calls loop
      st := 'ok'; fp := null; r := null; n := null;
      begin
        perform set_config('request.jwt.claim.sub', p.user_id::text, true);
        perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        if c = 'inventory_workspace_snapshot' then r := to_jsonb(public.inventory_workspace_snapshot(null::uuid));
        elsif c like 'inventory\_%' then execute format('select to_jsonb(public.%I())', c) into r;
        elsif c = 'direct select id from inventory_lots' then select count(id) into n from public.inventory_lots;
        elsif c = 'direct select unit_cost from inventory_lots' then select count(unit_cost) into n from public.inventory_lots;
        elsif c = 'direct select markup_percent from inventory_items' then select count(markup_percent) into n from public.inventory_items;
        elsif c = 'direct select package_cost from inventory_request_lines' then select count(package_cost) into n from public.inventory_request_lines;
        end if;
        execute 'reset role';
        fp := case when r is not null then
                (select coalesce(string_agg(k, ',' order by k), '') from jsonb_object_keys(case when jsonb_typeof(r) = 'object' then r else '{}'::jsonb end) k)
                || ' #' || left(md5(r::text), 10)
              else 'rows=' || coalesce(n::text, 'null') end;
      exception when others then
        st := 'error ' || sqlstate; fp := left(sqlerrm, 120);
      end;
      execute 'reset role';
      insert into inv_calls values (p_phase, p.label, c, st, fp);
    end loop;
  end loop;
end
$probe$;

-- ---------- step 2: before ----------
select pg_temp.inv_probe('before');

-- ---------- step 3: apply the lock ----------
-- >>> body >>>
do $lock$
declare
  t record;
  money_tables text[] := array['inventory_items', 'inventory_lots', 'inventory_request_lines', 'inventory_movements', 'inventory_price_history'];
  money_re constant text := '(cost|price|markup|margin|profit)';
  keep text;
  n_money int;
begin
  for t in
    select c.relname, c.relkind from pg_class c join pg_namespace s on s.oid = c.relnamespace
     where s.nspname = 'public' and c.relname like 'inventory\_%' and c.relkind in ('r', 'p', 'v', 'm')
     order by c.relname
  loop
    execute format('revoke all on table public.%I from anon', t.relname);
    if t.relkind in ('r', 'p') then
      execute format('alter table public.%I enable row level security', t.relname);
      execute format('revoke truncate, references, trigger on table public.%I from authenticated', t.relname);
    end if;
  end loop;

  foreach keep in array money_tables loop
    if to_regclass('public.' || keep) is null then continue; end if;
    select count(*) into n_money from information_schema.columns
     where table_schema = 'public' and table_name = keep and column_name ~* money_re;
    if n_money = 0 then raise exception 'inventory cost lock: % has no money column — check the regex', keep; end if;
    -- a table-level SELECT covers every column, so it has to go before column grants can hide anything
    execute format('revoke select on table public.%I from authenticated', keep);
    execute format('revoke select (%s) on table public.%I from authenticated',
      (select string_agg(quote_ident(column_name), ', ' order by ordinal_position) from information_schema.columns
        where table_schema = 'public' and table_name = keep and column_name ~* money_re), keep);
    execute format('grant select (%s) on table public.%I to authenticated',
      (select string_agg(quote_ident(column_name), ', ' order by ordinal_position) from information_schema.columns
        where table_schema = 'public' and table_name = keep and column_name !~* money_re), keep);
  end loop;
end
$lock$;
-- <<< body <<<

-- ---------- step 4: after ----------
select pg_temp.inv_probe('after');

-- RPCs and direct non-money reads: unchanged for every account
insert into inv_lock(step, who, expected, actual, ok)
select b.call, b.who, b.status || ' / ' || b.fingerprint, a.status || ' / ' || a.fingerprint,
       a.status = b.status and a.fingerprint = b.fingerprint
  from inv_calls b join inv_calls a on a.who = b.who and a.call = b.call and a.phase = 'after'
 where b.phase = 'before' and b.call not like 'direct select %cost%' and b.call not like 'direct select markup%';
-- direct money reads: refused for every account after the lock
insert into inv_lock(step, who, expected, actual, ok)
select a.call, a.who, 'error 42501 (was: ' || b.status || ' ' || b.fingerprint || ')', a.status || ' / ' || a.fingerprint, a.status = 'error 42501'
  from inv_calls a join inv_calls b on b.who = a.who and b.call = a.call and b.phase = 'before'
 where a.phase = 'after' and (a.call like 'direct select %cost%' or a.call like 'direct select markup%');

-- privileges / RLS after the lock
insert into inv_lock(step, who, expected, actual, ok)
select 'anon privileges', c.relname, 'none',
       concat_ws(',', case when has_table_privilege('anon', c.oid, 'SELECT') then 'SELECT' end,
                      case when has_table_privilege('anon', c.oid, 'INSERT') then 'INSERT' end,
                      case when has_table_privilege('anon', c.oid, 'UPDATE') then 'UPDATE' end,
                      case when has_table_privilege('anon', c.oid, 'DELETE') then 'DELETE' end,
                      case when has_table_privilege('anon', c.oid, 'TRUNCATE') then 'TRUNCATE' end,
                      case when has_any_column_privilege('anon', c.oid, 'SELECT') then 'column SELECT' end),
       not (has_table_privilege('anon', c.oid, 'SELECT') or has_table_privilege('anon', c.oid, 'INSERT') or has_table_privilege('anon', c.oid, 'UPDATE')
            or has_table_privilege('anon', c.oid, 'DELETE') or has_table_privilege('anon', c.oid, 'TRUNCATE') or has_any_column_privilege('anon', c.oid, 'SELECT'))
  from pg_class c join pg_namespace s on s.oid = c.relnamespace
 where s.nspname = 'public' and c.relname like 'inventory\_%' and c.relkind in ('r', 'p', 'v', 'm');
insert into inv_lock(step, who, expected, actual, ok)
select 'RLS enabled', c.relname, 'on', case when c.relrowsecurity then 'on' else 'OFF' end, c.relrowsecurity
  from pg_class c join pg_namespace s on s.oid = c.relnamespace
 where s.nspname = 'public' and c.relname like 'inventory\_%' and c.relkind in ('r', 'p');
insert into inv_lock(step, who, expected, actual, ok)
select 'authenticated: money column', table_name || '.' || column_name, 'no SELECT',
       case when has_column_privilege('authenticated', format('public.%I', table_name), column_name::text, 'SELECT') then 'SELECT' else 'no SELECT' end,
       not has_column_privilege('authenticated', format('public.%I', table_name), column_name::text, 'SELECT')
  from information_schema.columns
 where table_schema = 'public' and column_name ~* '(cost|price|markup|margin|profit)'
   and table_name in ('inventory_items', 'inventory_lots', 'inventory_request_lines', 'inventory_movements', 'inventory_price_history');
insert into inv_lock(step, who, expected, actual, ok)
select 'authenticated: other column', table_name || ' (' || count(*) || ' columns)', 'SELECT kept on all',
       count(*) filter (where has_column_privilege('authenticated', format('public.%I', table_name), column_name::text, 'SELECT'))::text || ' readable',
       bool_and(has_column_privilege('authenticated', format('public.%I', table_name), column_name::text, 'SELECT'))
  from information_schema.columns
 where table_schema = 'public' and column_name !~* '(cost|price|markup|margin|profit)'
   and table_name in ('inventory_items', 'inventory_lots', 'inventory_request_lines', 'inventory_movements', 'inventory_price_history')
 group by table_name;
insert into inv_lock(step, who, expected, actual, ok)
select 'authenticated write privileges kept', c.relname, 'INSERT/UPDATE/DELETE as before',
       concat_ws(',', case when has_table_privilege('authenticated', c.oid, 'INSERT') then 'INSERT' end,
                      case when has_table_privilege('authenticated', c.oid, 'UPDATE') then 'UPDATE' end,
                      case when has_table_privilege('authenticated', c.oid, 'DELETE') then 'DELETE' end),
       has_table_privilege('authenticated', c.oid, 'INSERT') = (b.table_acl ~ 'authenticated=[a-zA-Z]*a')
       and has_table_privilege('authenticated', c.oid, 'UPDATE') = (b.table_acl ~ 'authenticated=[a-zA-Z]*w')
       and has_table_privilege('authenticated', c.oid, 'DELETE') = (b.table_acl ~ 'authenticated=[a-zA-Z]*d')
  from pg_class c join pg_namespace s on s.oid = c.relnamespace join inv_acl_before b on b.object = c.relname
 where s.nspname = 'public' and c.relname like 'inventory\_%' and c.relkind in ('r', 'p') and b.table_acl <> '(default)';
-- anon really refused (not only by RLS)
do $anon$
declare t record; st text;
begin
  for t in select c.relname from pg_class c join pg_namespace s on s.oid = c.relnamespace
            where s.nspname = 'public' and c.relname in ('inventory_items', 'inventory_lots') loop
    st := 'allowed';
    begin
      perform set_config('request.jwt.claims', '{"role":"anon"}', true);
      execute 'set local role anon';
      execute format('select count(*) from public.%I', t.relname);
      execute 'reset role';
    exception when others then st := 'error ' || sqlstate;
    end;
    execute 'reset role';
    insert into inv_lock(step, who, expected, actual, ok) values ('anon direct select', t.relname, 'error 42501', st, st = 'error 42501');
  end loop;
end
$anon$;
-- functions / views on the live server that are NOT security definer and read these tables would now break — list them
insert into inv_lock(step, who, expected, actual, ok)
select 'invoker function reads money table', n.nspname || '.' || p.proname, 'none', 'SECURITY INVOKER', false
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where not p.prosecdef and n.nspname in ('public', 'clinic_finance', 'clinic_reception', 'clinic_people', 'clinic_prices')
   and p.prosrc ~ 'inventory_(items|lots|request_lines|movements|price_history)\M'
   and p.prosrc ~* '(cost|price|markup|margin|profit)'
   and has_function_privilege('authenticated', p.oid, 'EXECUTE');
insert into inv_lock(step, who, expected, actual, ok)
select 'security_invoker view over money table', v.schemaname || '.' || v.viewname, 'none', 'security_invoker view', false
  from pg_views v join pg_class c on c.relname = v.viewname join pg_namespace s on s.oid = c.relnamespace and s.nspname = v.schemaname
 where v.schemaname not in ('pg_catalog', 'information_schema')
   and coalesce(c.reloptions::text, '') ~ 'security_invoker=(true|on|1)'
   and v.definition ~ 'inventory_(items|lots|request_lines|movements|price_history)\M';

insert into inv_lock(step, who, expected, actual, ok)
select 'VERDICT', count(*) || ' checks', 'all ok', count(*) filter (where not ok) || ' failed', bool_and(ok) from inv_lock;
select n, step, who, expected, actual, ok from inv_lock order by ok, n;
rollback;
