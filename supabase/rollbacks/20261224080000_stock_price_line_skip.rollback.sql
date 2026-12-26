-- Rollback of 20261224080000_stock_price_line_skip: sync_stock goes back byte for byte. No data.
begin;
set local lock_timeout = '3s';
do $$ begin if to_regclass('clinic_reception.price_line_saved_defs') is null then raise exception 'الملف ده مش متطبّق'; end if; end $$;
-- >>> rollback >>>
do $$ declare r record; begin
  select * into r from clinic_reception.price_line_saved_defs;
  if (select md5(p.prosrc) from pg_proc p where p.oid = r.name::regprocedure) is distinct from r.new_md5 then raise exception 'sync_stock اتغيّرت بعد الملف ده — ارجع في الأحدث الأول'; end if;
  execute r.def;
end $$;
drop table clinic_reception.price_line_saved_defs;
-- <<< rollback <<<
commit;
