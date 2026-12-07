-- Rollback of 20261205130000_hr_early_leave.sql: restores payroll and the home inbox to the bodies they had before,
-- drops the early-leave RPC, notices, settings, log and acknowledgements. Approved permission requests are ordinary HR requests and stay.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_people.payroll_before_early_leave(uuid,date)') is null then raise exception 'الخروج بدري مش متطبّق'; end if;
end $$;

-- inbox: put the previous layer back under its old name
do $$ begin
  if to_regprocedure('clinic_finance.home_inbox_before_early_leave()') is not null then
    if to_regprocedure('public.personal_home_inbox()') is not null
       and pg_get_functiondef('public.personal_home_inbox()'::regprocedure) like '%early_leave_inbox_merge%' then
      drop function public.personal_home_inbox();
      alter function clinic_finance.home_inbox_before_early_leave() set schema public;
      alter function public.home_inbox_before_early_leave() rename to personal_home_inbox;
      revoke all on function public.personal_home_inbox() from public, anon;
      grant execute on function public.personal_home_inbox() to authenticated;
    else
      drop function clinic_finance.home_inbox_before_unread_daily();
      alter function clinic_finance.home_inbox_before_early_leave() rename to home_inbox_before_unread_daily;
      revoke all on function clinic_finance.home_inbox_before_unread_daily() from public, anon, authenticated;
    end if;
  end if;
end $$;

-- payroll
drop function public.hr_payroll_calculate(uuid, date);
alter function clinic_people.payroll_before_early_leave(uuid, date) rename to hr_payroll_calculate;
alter function clinic_people.hr_payroll_calculate(uuid, date) set schema public;
revoke all on function public.hr_payroll_calculate(uuid, date) from public, anon;
grant execute on function public.hr_payroll_calculate(uuid, date) to authenticated;

drop function public.hr_early_leave(text, jsonb);
drop function clinic_people.early_leave_inbox_merge(jsonb);
drop function clinic_people.early_leave_notices();
drop function clinic_people.early_leave_live(date, date);
drop function clinic_people.early_leave_viewer();
drop table clinic_people.early_leave_acks;
drop table clinic_people.early_leave_settings_log;
drop table clinic_people.early_leave_settings;
commit;
