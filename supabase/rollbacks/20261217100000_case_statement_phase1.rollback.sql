-- Rollback of 20261217100000_case_statement_phase1.sql: the reports are read-only, so removing them changes no data.
begin;
delete from public.report_access where report_code in ('case_statement', 'cases_by_employee', 'cases_compare');
delete from public.report_registry where code in ('case_statement', 'cases_by_employee', 'cases_compare');
drop function if exists public.report_cases_compare(date, date, uuid, jsonb);
drop function if exists public.report_cases_by_employee(date, date, uuid, jsonb);
drop function if exists public.report_case_statement(date, date, uuid, jsonb);
drop function if exists public.report_case_filters(uuid);
drop function if exists public.report_case_options(uuid);
drop function if exists public.report_case_lines(date, date, uuid);
drop function if exists public.report_filter_uuid(jsonb, text);
drop function if exists public.report_check_period_long(date, date);
commit;
