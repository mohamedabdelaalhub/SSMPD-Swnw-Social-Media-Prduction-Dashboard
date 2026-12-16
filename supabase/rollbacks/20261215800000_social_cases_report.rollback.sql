-- Rollback of 20261215800000_social_cases_report.sql: the report is read-only, so removing it changes no data.
begin;
delete from public.report_access where report_code = 'social_cases';
delete from public.report_registry where code = 'social_cases';
drop function if exists public.report_social_cases(date, date, uuid);
drop function if exists clinic_reception.social_case_money(uuid);
commit;
