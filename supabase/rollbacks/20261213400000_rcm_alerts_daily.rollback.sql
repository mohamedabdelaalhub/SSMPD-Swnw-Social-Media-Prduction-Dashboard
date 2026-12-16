-- Rollback of 20261213400000 (RCM 1e): stops the daily job, drops the day summary, the sweep, the recipients helper and the alert log,
-- deletes the 'rcm_approval_age' notices (fixed text, counts only) and restores the saved staff_notifications kind list. Nothing else touched.
begin;
do $$ begin
  if not exists (select 1 from clinic_reception.approval_cases_saved_defs where name = 'staff_notifications_kind_check_before_rcm_alerts') then
    raise exception 'الملف ده مش متطبّق'; end if;
  if to_regclass('cron.job') is not null and exists (select 1 from cron.job where jobname = 'rcm-approval-alerts-daily') then
    perform cron.unschedule('rcm-approval-alerts-daily'); end if;
end $$;
drop function public.clinic_rcm_day_summary(uuid, date, date, uuid);
drop function clinic_reception.approval_alerts_sweep(date);
drop function clinic_reception.rcm_alert_recipients(uuid, text[]);
drop table clinic_reception.approval_case_alerts;
delete from public.staff_notifications where kind = 'rcm_approval_age';
do $$ declare d text := (select def from clinic_reception.approval_cases_saved_defs where name = 'staff_notifications_kind_check_before_rcm_alerts');
begin
  alter table public.staff_notifications drop constraint staff_notifications_kind_check;
  execute 'alter table public.staff_notifications add constraint staff_notifications_kind_check ' || d;
  delete from clinic_reception.approval_cases_saved_defs where name = 'staff_notifications_kind_check_before_rcm_alerts';
end $$;
commit;
