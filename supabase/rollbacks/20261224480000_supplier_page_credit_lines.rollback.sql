-- Exact rollback of 20261224480000_supplier_page_credit_lines: the two bodies come back as they were.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.supplier_page_credit_saved_defs') is null then raise exception 'الملف 20261224480000 مش متطبق'; end if;
  for r in select * from clinic_finance.supplier_page_credit_saved_defs loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% اتغيرت بعد الملف ده: رجّع اللي بعده الأول', r.name; end if;
    execute r.def;
  end loop;
end $$;
drop table clinic_finance.supplier_page_credit_saved_defs;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
