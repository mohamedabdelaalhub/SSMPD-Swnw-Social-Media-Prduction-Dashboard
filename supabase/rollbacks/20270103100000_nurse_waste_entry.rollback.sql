-- rollback of 20270103100000_nurse_waste_entry. The stock movements and their ledger entries stay: they are real stock. Refused once a nurse has recorded something,
-- because the review (who, seen or wrong) would be lost; then hide the button instead. clinic_reception.stores_ops goes back letter by letter (md5).
begin;
set local lock_timeout = '5s';

-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_reception.nurse_waste_entries') is null then raise exception 'غير مطبق'; end if;
  if exists (select 1 from clinic_reception.nurse_waste_entries) then raise exception 'يوجد هالك مسجل من التمريض، والتراجع يحذف مراجعته'; end if;
end $$;
drop function public.nurse_waste(text, jsonb);
drop function clinic_reception.nurse_waste_row(clinic_reception.nurse_waste_entries);
drop function clinic_reception.nurse_waste_reason(text, text);
drop function clinic_reception.nurse_waste_clean_reversal();
drop function clinic_reception.nurse_waste_stores();
drop table clinic_reception.nurse_waste_entries;
do $p$ declare h text; d text; begin
  select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure('clinic_reception.stores_ops(timestamptz,timestamptz,uuid[])');
  if h is distinct from '18c9b257fee599c1236b2b997bf4861b' then raise exception 'نص stores_ops مختلف عن المتوقع (md5 %)', h; end if;
  d := pg_get_functiondef('clinic_reception.stores_ops(timestamptz,timestamptz,uuid[])'::regprocedure);
  execute replace(d, $t$not in ('supplier_return', 'asset_classification', 'nurse_waste_return')$t$, $t$not in ('supplier_return', 'asset_classification')$t$);
  select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure('clinic_reception.stores_ops(timestamptz,timestamptz,uuid[])');
  if h is distinct from 'ca978c5f4f326fe4ac14ee0c92173e3c' then raise exception 'نص stores_ops بعد التعديل مختلف عن المتوقع (md5 %)', h; end if;
end $p$;
-- <<< rollback <<<

notify pgrst, 'reload schema';
commit;
