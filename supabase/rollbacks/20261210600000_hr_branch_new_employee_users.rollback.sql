-- Rollback for 20261210600000_hr_branch_new_employee_users.sql: drops the 3 new functions. No existing function, table, trigger or grant
-- was changed, so nothing else to restore. Branch moves / admin_branches rows made through hr_save_employee_in_branch stay (they are H1
-- moves with their log rows, and logins in their branch) — undo them one by one from the screens if ever needed.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.hr_save_employee_in_branch(jsonb,text,text,uuid,uuid)') is null then raise exception 'الملف ده مش متطبق'; end if;
end $$;
drop function public.admin_users_branches();
drop function public.hr_save_employee_in_branch(jsonb, text, text, uuid, uuid);
drop function public.hr_new_employee_branches();
notify pgrst, 'reload schema';
commit;
