-- Exact rollback of 20261211400000_reception_store_stock: drops the one read-only function. Nothing else is touched.
-- The screens hide the store availability by themselves when the function is missing (reception-store-stock.js).
begin;
set local lock_timeout = '5s';
do $$
begin
  if to_regprocedure('public.clinic_reception_store_stock(uuid,uuid[])') is null then
    raise exception 'الملف ده مش متطبّق (clinic_reception_store_stock مش موجودة)'; end if;
end $$;
drop function public.clinic_reception_store_stock(uuid, uuid[]);
notify pgrst, 'reload schema';
commit;
