-- Rollback of 20261210490000_leads_rpcs_branch.sql: the 10 leads RPCs read every branch again (exact previous bodies).
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('public.leads_rpcs_branch_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
  for r in select def from public.leads_rpcs_branch_saved_defs loop execute r.def; end loop;
end $$;
drop function if exists public.lead_row_in_scope(uuid);
drop table public.leads_rpcs_branch_saved_defs;
commit;
