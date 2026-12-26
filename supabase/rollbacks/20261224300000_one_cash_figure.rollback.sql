-- Exact rollback of 20261224300000_one_cash_figure.sql: every body goes back as it was. Entries posted meanwhile stay.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$ declare r record; begin
  if to_regclass('clinic_finance.one_figure_saved_defs') is null then raise exception 'الملف مش مطبق'; end if;
  for r in select def from clinic_finance.one_figure_saved_defs order by sig loop execute r.def; end loop;
end $$;
drop function clinic_finance.cash_limit_counted(uuid);
drop function clinic_finance.promised_is_there(uuid);
drop function clinic_finance.in_transit_text();
drop table clinic_finance.one_figure_saved_defs;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
