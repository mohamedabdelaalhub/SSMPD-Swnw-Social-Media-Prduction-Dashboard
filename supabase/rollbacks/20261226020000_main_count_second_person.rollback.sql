-- Rollback of 20261226020000_main_count_second_person.sql: puts back the exact saved body. No count or shift changes.
-- Run it before the rollback of 20261223190000.
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.main_second_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for r in select def from clinic_finance.main_second_saved_defs loop execute r.def; end loop;
end $$;
drop table clinic_finance.main_second_saved_defs;
notify pgrst, 'reload schema';
commit;
