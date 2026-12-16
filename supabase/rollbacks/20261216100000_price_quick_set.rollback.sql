-- Rollback of 20261216100000_price_quick_set: drops the quick-price functions. Prices already changed through it stay as they are
-- (every change is in clinic_prices.audit action 'quick_price' with its old price, to be put back by hand through the list if wanted).
begin;
set local lock_timeout = '5s';
drop function public.price_quick_set(uuid, numeric, date, text);
drop function public.price_quick_context();
drop function clinic_prices.quick_current_price(uuid);
drop function clinic_prices.quick_center_list();
notify pgrst, 'reload schema';
commit;
