-- Rollback of 20261210540000_contracts_branch.sql: contracting entities go back to one list with no branch; the restrictive policies are dropped
-- from exactly the tables listed in public.contracts_branch_scope_tables.
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('public.contracts_branch_scope_tables') is null then raise exception 'الملف مش متطبّق'; end if;
  for r in select distinct table_name from public.contracts_branch_scope_tables loop
    execute format('drop policy if exists contracts_branch_scope on public.%I', r.table_name);
  end loop;
end $$;
drop trigger if exists contracting_aa_branch_stamp on public.contracting_entities;
drop function if exists public.contracting_branch_stamp();
drop function if exists public.contracting_contract_in_scope(uuid);
drop function if exists public.contracting_agreement_in_scope(uuid);
drop function if exists public.contracting_entity_in_scope(uuid);
drop index if exists public.contracting_entities_branch_idx;
alter table public.contracting_entities drop column if exists branch_id;
drop table public.contracts_branch_scope_tables;
commit;
