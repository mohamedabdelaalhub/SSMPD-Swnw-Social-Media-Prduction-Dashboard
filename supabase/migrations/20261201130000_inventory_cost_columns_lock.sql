-- Inventory cost lock (security item, «فصل الأرقام المالية» PR0 — main chat 7, 2026-12-01).
-- Owner rule 2026-11-28: purchase cost / margin «ما يتبعتش من السيرفر أصلاً» to any role except accountant, financial
-- manager, general manager, super admin. The RPCs already strip cost (20261128140000_hide_supply_cost.sql), but the tables
-- themselves were readable directly through the REST API: RLS `inventory_can_view()` lets every staff member with store
-- view (nursing, reception, sono doctor…) `select unit_cost …` from public.inventory_lots, and the live table grants gave
-- anon + authenticated ALL privileges, cost columns included.
--
-- What this does (privileges only — no data, no function, no policy is changed):
--   1) RLS stays / becomes enabled on every public.inventory_* table (idempotent).
--   2) anon loses every privilege on every public.inventory_* table and view (no anon page reads inventory).
--   3) authenticated loses TRUNCATE / REFERENCES / TRIGGER on those tables (TRUNCATE ignores RLS; the dashboard never uses them).
--   4) On the tables that carry money columns, authenticated keeps SELECT on every column EXCEPT the money ones
--      (any column whose name contains cost / price / markup / margin / profit). Nothing in the browser reads those columns
--      directly (the only direct read is render-accounting.js: inventory_items id,name,base_unit). Every inventory screen
--      goes through SECURITY DEFINER RPCs, which run as the owner and are not affected.
--   INSERT / UPDATE / DELETE for authenticated stay exactly as they are (still governed by the existing RLS policies).
-- Rollback: supabase/rollbacks/20261201130000_inventory_cost_columns_lock.rollback.sql
-- Live dry-run (rolled back): tests/inventory-cost-lock-live-rollback.sql
begin;
-- >>> body (copied verbatim into tests/inventory-cost-lock-live-rollback.sql — keep both in sync; tests/inventory-cost-lock-sql.cjs checks) >>>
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
commit;
