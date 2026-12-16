-- Rollback for 20261210600000_hr_branch_new_employee_users.sql: drops the 3 public functions, the hr_account_jobs_branch trigger and its 2
-- helpers. No existing function body, column or grant was changed, so nothing else to restore. Branch moves / admin_branches rows made
-- meanwhile stay (H1 moves with their log rows; new logins in their employee's branch) — undo them one by one from the screens if needed.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.hr_save_employee_in_branch(jsonb,text,text,uuid,uuid)') is null then raise exception 'الملف ده مش متطبق'; end if;
end $$;
drop function public.admin_users_branches();
drop function public.hr_save_employee_in_branch(jsonb, text, text, uuid, uuid);
drop function public.hr_new_employee_branches();
drop trigger hr_account_jobs_branch on public.hr_account_jobs;
drop function clinic_people.hr_account_jobs_branch();
drop function clinic_people.login_follow_branch(uuid, uuid);
notify pgrst, 'reload schema';
commit;
