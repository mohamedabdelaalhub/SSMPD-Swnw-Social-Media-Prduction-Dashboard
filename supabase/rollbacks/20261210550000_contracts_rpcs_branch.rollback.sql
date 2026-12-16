-- Rollback of 20261210550000_contracts_rpcs_branch.sql: the 9 contracts RPCs read every branch again (exact previous bodies).
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('public.contracts_rpcs_branch_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
  for r in select def from public.contracts_rpcs_branch_saved_defs loop execute r.def; end loop;
end $$;
drop table public.contracts_rpcs_branch_saved_defs;
commit;
