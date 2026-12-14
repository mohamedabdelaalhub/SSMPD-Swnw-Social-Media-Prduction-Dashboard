-- Exact rollback of 20261214260000_business_date_reports_p2a (the seven reports back on the Cairo calendar date).
-- ORDER: roll this file back BEFORE 20261214240000_business_date (that rollback refuses while this file is applied).
--   * refused when the file is not applied, or when a LATER file changed one of the seven functions after this one (its text is no longer
--     the one this file wrote): roll that later file back first;
--   * each function gets its saved text back byte-for-byte; the saved-defs table is dropped. No data is touched.
begin;
set local lock_timeout = '5s';

do $$
declare r record;
begin
  if to_regclass('clinic_finance.business_date_p2a_saved_defs') is null then raise exception 'الملف 20261214260000 مش متطبّق'; end if;
  for r in select sig, patched from clinic_finance.business_date_p2a_saved_defs order by sig loop
    if pg_get_functiondef(r.sig::regprocedure) is distinct from r.patched then
      raise exception 'الدالة % اتغيّرت بعد 20261214260000 (ملف أحدث عدّلها) — ارجع الملف ده الأول', r.sig; end if;
  end loop;
  for r in select sig, def from clinic_finance.business_date_p2a_saved_defs order by sig loop
    execute r.def;
  end loop;
end $$;

drop table clinic_finance.business_date_p2a_saved_defs;

notify pgrst, 'reload schema';
commit;
