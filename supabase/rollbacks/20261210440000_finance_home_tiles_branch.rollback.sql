-- Rollback for 20261210440000_finance_home_tiles_branch.sql: public.clinic_finance_overview() gets back the EXACT body it had (saved in
-- clinic_finance.home_tiles_saved_defs — the PR A body).
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if to_regclass('clinic_finance.home_tiles_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  if (select count(*) from clinic_finance.home_tiles_saved_defs) <> 1 then raise exception 'النسخة المحفوظة ناقصة'; end if;
  for r in select def from clinic_finance.home_tiles_saved_defs loop execute r.def; end loop;
end $$;
drop table clinic_finance.home_tiles_saved_defs;
notify pgrst, 'reload schema';
commit;
