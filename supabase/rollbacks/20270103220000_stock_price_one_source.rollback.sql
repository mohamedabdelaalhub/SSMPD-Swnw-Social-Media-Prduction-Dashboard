-- Rollback of 20270103220000_stock_price_one_source: sync_stock and catalog_operation go back byte for byte, the copy from the reception to the store is on
-- again, the new functions and triggers go. No price, cost, movement or invoice is rewritten here: the old formula works on them at the next sync_stock.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_reception.store_price_saved_defs') is null then raise exception 'الملف ده مش متطبّق'; end if;
  for r in select * from clinic_reception.store_price_saved_defs where name <> 'trigger' order by name loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.name::regprocedure) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد الملف ده — ارجع في الأحدث الأول', r.name; end if;
    execute r.def;
  end loop;
  execute (select def from clinic_reception.store_price_saved_defs where name = 'trigger');
end $$;
drop trigger reception_store_price_follow on public.inventory_items;
drop trigger inventory_unpurchased_markup on public.inventory_items;
drop trigger inventory_price_new_lot on public.inventory_movements;
drop function clinic_reception.store_price_follow();
drop function clinic_finance.inventory_unpurchased_markup();
drop function clinic_finance.inventory_price_new_lot();
drop function clinic_reception.items_from_store(uuid, uuid);
drop function clinic_finance.inventory_unlotted_cost(uuid);
drop function clinic_finance.inventory_store_cost(uuid);
drop function clinic_reception.store_price_take(text[]);
drop table clinic_reception.store_price_keep;
drop table clinic_reception.store_price_saved_defs;
-- <<< rollback <<<
commit;
