-- Rollback of 20261201180000_finance_expenses_daily_report.sql («التقرير اليومي من الإيميلين»).
-- Refuses once a report exists (the owner's archive) — his decision first. Restores public.personal_home_inbox() exactly as before.
begin;
do $$ begin
  if to_regclass('clinic_finance.ec_daily_reports') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.ec_daily_reports) then raise exception 'فيه تقارير يومية اتعملت — الرجوع محتاج قرار المالك'; end if;
end $$;
do $$ begin
  if to_regprocedure('clinic_finance.home_inbox_before_ec_report()') is not null then
    drop function public.personal_home_inbox();
    alter function clinic_finance.home_inbox_before_ec_report() set schema public;
    alter function public.home_inbox_before_ec_report() rename to personal_home_inbox;
    revoke all on function public.personal_home_inbox() from public, anon;
    grant execute on function public.personal_home_inbox() to authenticated;
  end if;
end $$;
drop function clinic_finance.ec_inbox_merge(jsonb), clinic_finance.ec_report_notices();
drop function public.clinic_finance_expenses_reports(text, jsonb), public.ec_report_store(jsonb), public.ec_report_due(boolean);
drop table clinic_finance.ec_daily_reports;
alter table clinic_finance.ec_settings drop column report_hour, drop column report_enabled;
commit;
