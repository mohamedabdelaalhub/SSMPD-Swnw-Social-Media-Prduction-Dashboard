-- Rollback of 20261210480000_home_kpi_branch.sql: the bell lists every branch's staff-KPI alerts again (exact previous body).
begin;
set local lock_timeout = '5s';
do $$ declare d text; begin
  select def into d from public.home_kpi_branch_saved_defs where name = 'kpi_inbox';
  if d is null then raise exception 'الملف مش متطبّق'; end if;
  execute d;
end $$;
drop function if exists public.staff_in_scope(uuid);
drop table public.home_kpi_branch_saved_defs;
commit;
