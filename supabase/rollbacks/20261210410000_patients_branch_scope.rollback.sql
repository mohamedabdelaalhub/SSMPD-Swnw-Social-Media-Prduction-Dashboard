-- Rollback of 20261210410000_patients_branch_scope.sql: every patient read goes back to the role rules only (no branch limit, the financial
-- manager back to the previous rule). Exact previous bodies from public.patients_branch_scope_saved_defs; the restrictive policies dropped
-- from exactly the tables listed in public.patients_branch_scope_tables.
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('public.patients_branch_scope_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
  for r in select def from public.patients_branch_scope_saved_defs loop execute r.def; end loop;
  for r in select table_name from public.patients_branch_scope_tables loop
    execute format('drop policy if exists patients_branch_scope on public.%I', r.table_name);
  end loop;
end $$;
drop function if exists public.patient_in_scope(uuid);
drop function if exists public.patient_branch_ok(uuid);
drop function if exists public.patient_branch_ids();
drop table public.patients_branch_scope_tables;
drop table public.patients_branch_scope_saved_defs;
commit;
