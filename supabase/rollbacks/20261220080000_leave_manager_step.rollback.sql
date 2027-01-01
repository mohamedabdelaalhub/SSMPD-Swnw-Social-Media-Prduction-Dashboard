-- Rollback of 20261220080000_leave_manager_step — exact: the previous inbox body gets its public name and grants back; the manager RPC, the
-- routing / guard triggers and helpers go; the five manager columns are dropped (a leave whose manager approved stays pending for HR, a
-- leave the manager rejected stays rejected — its reason is in review_note and in clinic_people.audit).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.hr_leave_manager(text,jsonb)') is null then raise exception 'الملف مش متطبق'; end if;
end $$;
-- >>> rollback >>>
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_leave_mgr() set schema public;
alter function public.review_inbox_before_leave_mgr() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.hr_leave_manager(text, jsonb);
drop trigger requests_leave_manager_guard on clinic_people.requests;
drop trigger requests_leave_manager_route on clinic_people.requests;
drop function clinic_people.leave_manager_guard();
drop function clinic_people.leave_manager_route();
drop function clinic_people.leave_manager_waiting(uuid);
drop function clinic_people.direct_manager_admin(uuid);
alter table clinic_people.requests drop column manager_note, drop column manager_at, drop column manager_by, drop column manager_status,
  drop column manager_admin_id;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
