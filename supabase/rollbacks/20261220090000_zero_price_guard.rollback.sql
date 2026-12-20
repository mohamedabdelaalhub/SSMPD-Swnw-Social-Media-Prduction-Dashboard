-- Exact rollback of 20261220090000_zero_price_guard: drops the two price-keep triggers, the movement guard, the read-only list and the
-- zero-event log. No existing function body was changed by the migration, so nothing else needs restoring. Prices kept by Line 1 stay
-- as they are (they are the prices the items had before).
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
drop trigger if exists zzzz_reception_price_keep on clinic_reception.items;
drop trigger if exists zzzz_inventory_price_keep on public.inventory_items;
drop trigger if exists reception_price_missing_guard on clinic_reception.movements;
drop function if exists public.inventory_items_without_price();
drop function if exists clinic_reception.price_missing_guard();
drop function if exists clinic_reception.supply_price_missing(uuid, uuid);
drop function if exists clinic_reception.price_keep_inventory();
drop function if exists clinic_reception.price_keep_reception();
drop table if exists clinic_reception.price_zero_events;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
