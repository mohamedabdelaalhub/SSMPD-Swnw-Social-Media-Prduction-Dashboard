-- Rollback for 20261228180000_supplies_price_review.sql. Prices are not changed: items held or approved stay «سعر بيع ثابت»
-- at the price they have (leave it from «تسعير الأصناف» if a percentage is wanted again). The waiting list is dropped.
begin;
set local lock_timeout = '5s';
do $$ declare d text; begin
  d := pg_get_functiondef('clinic_finance.supplier_receive_base(uuid,jsonb,text)'::regprocedure);
  execute replace(d, E'\n  perform clinic_finance.supply_price_hold(ln.item_id, cost, q);', '');
  d := pg_get_functiondef('public.inventory_set_fixed_price(uuid,numeric)'::regprocedure);
  execute replace(d, ' or coalesce(current_setting(''inventory.price_review_approval'', true), '''') = ''1'') then', ') then');
end $$;
drop trigger if exists supply_price_hold_pharmacy on public.inventory_movements;
drop function public.supply_price_review(text, jsonb);
drop function clinic_finance.supply_price_is_dental(uuid);
drop function clinic_finance.supply_price_hold_movement();
drop function clinic_finance.supply_price_hold(uuid, numeric, numeric);
drop table clinic_finance.supply_price_reviews;
drop table clinic_finance.supply_price_tiers;
commit;
