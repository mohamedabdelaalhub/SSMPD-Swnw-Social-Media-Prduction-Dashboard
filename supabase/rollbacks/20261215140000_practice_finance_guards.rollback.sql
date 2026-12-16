-- Exact rollback of 20261215140000_practice_finance_guards: every patched function gets its saved body back (create or replace — grants
-- kept), then the saved-defs table is dropped. clinic_reception.ws_is_live stays (it belongs to 20261214280000).
-- Refused if any of those functions was changed again after this file (its body is no longer the one this file wrote).
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.practice_finance_guard_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  for r in select sig, patched from clinic_finance.practice_finance_guard_saved_defs loop
    if pg_get_functiondef(r.sig::regprocedure) is distinct from r.patched then
      raise exception '% اتعدّلت بعد الملف ده — ارجع الملف اللي بعده الأول', r.sig; end if;
  end loop;
  for r in select def from clinic_finance.practice_finance_guard_saved_defs loop execute r.def; end loop;
end $$;
drop table clinic_finance.practice_finance_guard_saved_defs;
notify pgrst, 'reload schema';
commit;
