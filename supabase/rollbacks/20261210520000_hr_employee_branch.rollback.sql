-- Rollback for 20261210520000_hr_employee_branch.sql: drops the 2 RPCs, the trigger + its function, the mover helper, the move log and
-- clinic_people.people.branch_id. No existing function body was changed, so nothing else to restore.
-- Refuses once anybody was moved (a person off the default branch, or any move logged): dropping would lose that silently — decide first.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_people.people_branch_log') is null then raise exception 'الملف ده مش متطبق'; end if;
  if exists (select 1 from clinic_people.people where branch_id is distinct from public.default_branch_id())
     or exists (select 1 from clinic_people.people_branch_log)
    then raise exception 'فيه موظفين اتنقلوا لفرع تاني — الرجوع هيضيّع النقل ده، راجع المالك الأول'; end if;
end $$;
drop function public.hr_set_employee_branch(uuid, uuid, text);
drop function public.hr_employee_branch(uuid);
drop trigger people_aa_branch_stamp on clinic_people.people;
drop function clinic_people.people_branch_stamp();
drop function clinic_people.branch_mover();
drop table clinic_people.people_branch_log;
drop index clinic_people.people_branch_idx;
alter table clinic_people.people drop column branch_id;
notify pgrst, 'reload schema';
commit;
