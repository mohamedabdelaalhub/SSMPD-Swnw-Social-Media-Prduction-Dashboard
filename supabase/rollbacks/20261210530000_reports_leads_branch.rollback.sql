-- Rollback of 20261210530000_reports_leads_branch.sql: the 4 reports' leads parts ignore the report branch again (exact previous bodies).
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('public.reports_leads_branch_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
  for r in select def from public.reports_leads_branch_saved_defs loop execute r.def; end loop;
end $$;
drop table public.reports_leads_branch_saved_defs;
commit;
