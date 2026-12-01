-- Rollback of 20261201130000_inventory_cost_columns_lock: puts back the table grants the live server had before
-- (read by the main chat 2026-12-01: anon and authenticated held ALL table privileges on public.inventory_items /
-- public.inventory_lots, cost columns included — the Supabase default for every public table). The exact pre-change
-- ACL of every public.inventory_* object is printed by step 1 of tests/inventory-cost-lock-live-rollback.sql; save
-- that output as security_backups/20261201_inventory_acl_before.txt before applying the migration, and if any object
-- there did NOT have ALL for anon, drop it from this rollback before running it.
-- RLS is left enabled (the migration only re-asserted it; it was already on for the tables the dashboard uses).
-- Live snapshot saved: security_backups/20261201_inventory_acl_before.txt (all 21 objects had ALL for anon + authenticated, so this
-- rollback is exact).
-- WARNING: running this re-opens the cost columns and the anon grants. Use only if the lock broke a screen.
begin;
do $rb$
declare t record;
begin
  for t in
    select c.relname from pg_class c join pg_namespace s on s.oid = c.relnamespace
     where s.nspname = 'public' and c.relname like 'inventory\_%' and c.relkind in ('r', 'p', 'v', 'm')
  loop
    execute format('grant all on table public.%I to anon, authenticated', t.relname);
  end loop;
  -- the column-level SELECT grants the migration added are redundant once the table-level grant is back; drop them so
  -- the ACL reads exactly as before
  for t in
    select distinct table_name, column_name from information_schema.column_privileges
     where table_schema = 'public' and grantee = 'authenticated' and privilege_type = 'SELECT'
       and table_name in ('inventory_items', 'inventory_lots', 'inventory_request_lines', 'inventory_movements', 'inventory_price_history')
  loop
    execute format('revoke select (%I) on table public.%I from authenticated', t.column_name, t.table_name);
  end loop;
  for t in
    select c.relname from pg_class c join pg_namespace s on s.oid = c.relnamespace
     where s.nspname = 'public' and c.relname in ('inventory_items', 'inventory_lots', 'inventory_request_lines', 'inventory_movements', 'inventory_price_history')
  loop
    execute format('grant all on table public.%I to authenticated', t.relname);
  end loop;
end
$rb$;
commit;
