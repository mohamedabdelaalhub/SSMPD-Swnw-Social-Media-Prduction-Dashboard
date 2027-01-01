-- Rollback for 20261223210000_cash_flow_drawers.sql: the previous body of the report, exactly. No data was changed.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('public.cash_flow_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
  execute (select def from public.cash_flow_saved_defs where name = 'report_cash_flow');
end $$;
drop table public.cash_flow_saved_defs;
notify pgrst, 'reload schema';
commit;
