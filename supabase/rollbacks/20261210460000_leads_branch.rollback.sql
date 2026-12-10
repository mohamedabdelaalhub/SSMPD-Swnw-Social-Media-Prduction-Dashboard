-- Rollback of 20261210460000_leads_branch.sql: leads go back to one list with no branch; the restrictive policies are dropped from exactly
-- the tables listed in public.leads_branch_scope_tables.
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('public.leads_branch_scope_tables') is null then raise exception 'الملف مش متطبّق'; end if;
  for r in select table_name from public.leads_branch_scope_tables loop
    execute format('drop policy if exists leads_branch_scope on public.%I', r.table_name);
  end loop;
end $$;
drop trigger if exists lead_aa_branch_stamp on public.leads;
drop function if exists public.leads_branch_stamp();
drop function if exists public.lead_in_scope(uuid);
drop function if exists public.branch_read_ids();
drop index if exists public.leads_branch_idx;
alter table public.leads drop column if exists branch_id;
drop table public.leads_branch_scope_tables;
commit;
