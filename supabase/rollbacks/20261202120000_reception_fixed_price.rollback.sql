-- Rollback for 20261202120000_reception_fixed_price.sql. Prices already written stay until the next sync_stock recomputes them.
begin;
drop trigger if exists zz_reception_fixed_price on clinic_reception.items;
drop trigger if exists reception_fixed_price_follow on public.inventory_items;
drop function if exists clinic_reception.fixed_price_guard();
drop function if exists clinic_reception.fixed_price_follow();
commit;
