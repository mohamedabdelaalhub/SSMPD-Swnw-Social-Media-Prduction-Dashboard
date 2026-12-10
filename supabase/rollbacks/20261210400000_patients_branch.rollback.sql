-- Rollback of 20261210400000_patients_branch.sql: the archive goes back to one list with no branch. Nothing else changed.
begin;
set local lock_timeout = '5s';
drop trigger if exists patients_branch_stamp on public.patients;
drop function if exists public.patients_branch_stamp();
drop index if exists public.patients_branch_idx;
alter table public.patients drop column if exists branch_id;
commit;
