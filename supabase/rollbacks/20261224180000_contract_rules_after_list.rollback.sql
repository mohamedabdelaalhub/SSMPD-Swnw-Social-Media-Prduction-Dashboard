-- Rollback of 20261224180000_contract_rules_after_list: the eleven functions come back exactly as saved. Run it BEFORE the rollback of 20261224100000 or
-- 20261224040000. Lines priced meanwhile keep their price; the two extra keys in their quote snapshot stay and nothing reads them.
begin;
set local lock_timeout = '3s';
do $$ declare r record; begin
  if to_regclass('clinic_reception.contract_rules_saved_defs') is null then raise exception 'الملف ده مش متطبّق'; end if;
  for r in select * from clinic_reception.contract_rules_saved_defs loop
    if (select md5(prosrc) from pg_proc where oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد التطبيق — راجع الفرق الأول', r.name; end if;
  end loop;
end $$;
-- >>> rollback >>>
do $$ declare r record; begin
  for r in select * from clinic_reception.contract_rules_saved_defs loop execute r.def; end loop;
end $$;
drop function clinic_reception.contract_price_of(uuid, uuid, date);
drop function clinic_reception.letter_total_check();
drop function clinic_reception.contract_excludes(uuid, uuid);
drop table clinic_reception.contract_rules_saved_defs;
-- <<< rollback <<<
commit;
