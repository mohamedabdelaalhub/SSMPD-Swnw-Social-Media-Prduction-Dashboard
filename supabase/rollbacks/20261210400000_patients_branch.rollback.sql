-- Rollback of 20261210400000_patients_branch.sql: the archive goes back to one list with no branch; the file-code default comes back exactly
-- as it was (saved in public.patients_branch_saved). Zamzam's own counter rows (public.branch_doc_counters kind 'P') stay — harmless.
begin;
set local lock_timeout = '5s';
do $$ declare d text; begin
  select def into d from public.patients_branch_saved where name = 'patient_code_default';
  if d is null then raise exception 'الملف مش متطبّق'; end if;
  execute 'alter table public.patients alter column patient_code set default ' || d;
end $$;
drop trigger if exists patient_aa_branch_stamp on public.patients;
drop function if exists public.patients_branch_stamp();
drop index if exists public.patients_branch_idx;
alter table public.patients drop column if exists branch_id;
drop table public.patients_branch_saved;
commit;
