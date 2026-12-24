-- Rollback of 20261224150000_supplier_pay_review_window: the four functions go back byte for byte, same rights. No data.
begin;
set local lock_timeout = '3s';
do $$ begin if to_regclass('clinic_finance.supplier_review_saved_defs') is null then raise exception 'الملف ده مش متطبّق'; end if; end $$;
-- >>> rollback >>>
do $$ declare r record; begin
  for r in select * from clinic_finance.supplier_review_saved_defs order by name loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد الملف ده — ارجع في الأحدث الأول', r.name; end if;
    execute r.def;
  end loop;
end $$;
drop function clinic_finance.inbox_main_shifts();
drop function clinic_finance.cash_short_text(uuid, numeric);
drop function clinic_finance.supplier_pay_problem(uuid, numeric, boolean);
drop function clinic_finance.money_text(numeric);
drop table clinic_finance.supplier_review_saved_defs;
-- <<< rollback <<<
commit;
