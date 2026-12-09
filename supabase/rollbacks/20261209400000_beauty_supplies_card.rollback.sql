-- Rollback for 20261209400000_beauty_supplies_card.sql: the bell returns to the exact previous chain (the function this migration
-- renamed to clinic_finance.home_inbox_before_beauty_supplies is moved back unchanged — i.e. the version live after #1315
-- 20261209200000 «تنبيه النظام», whose system-alert merge sits below it and is not touched), the auto trigger and the two
-- RPCs go, the two tables go. Inventory alerts, purchase requests and «خلص» stock movements already recorded stay (they are normal
-- inventory records, reviewed and received in the inventory screens).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.home_inbox_before_beauty_supplies()') is null then raise exception 'الملف ده مش متطبق'; end if;
end $$;
drop trigger if exists zz_beauty_supplies_auto on public.inventory_movements;
drop function public.personal_home_inbox();
alter function clinic_finance.home_inbox_before_beauty_supplies() set schema public;
alter function public.home_inbox_before_beauty_supplies() rename to personal_home_inbox;
revoke all on function public.personal_home_inbox() from public, anon;
grant execute on function public.personal_home_inbox() to authenticated;
drop function public.beauty_supplies_report(uuid, text);
drop function public.beauty_supplies_card();
drop function clinic_finance.beauty_inbox_merge(jsonb);
drop function clinic_finance.beauty_notices_feed();
drop function clinic_finance.beauty_auto();
drop function clinic_finance.beauty_raise(uuid, text, uuid);
drop function clinic_finance.beauty_open_request(uuid);
drop function clinic_finance.beauty_last_supplier(uuid);
drop function clinic_finance.beauty_item_ok(uuid);
drop function clinic_finance.beauty_can_report();
drop function clinic_finance.beauty_is_doctor();
drop function clinic_finance.beauty_category();
do $$ begin
  if exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'beauty_supply_notices') then
    execute 'alter publication supabase_realtime drop table public.beauty_supply_notices';
  end if;
end $$;
drop table public.beauty_supply_notices;
drop table public.beauty_supply_doctors;
notify pgrst, 'reload schema';
commit;
