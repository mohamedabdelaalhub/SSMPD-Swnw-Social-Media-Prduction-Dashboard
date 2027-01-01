-- Rollback of 20261217110000_case_statement_phase2.sql: the reports are read-only, so removing them changes no data.
begin;
delete from public.report_access where report_code in ('cases_by_department', 'cases_by_doctor', 'top_services', 'peak_hours', 'avg_case_value', 'discounts_by_employee', 'lost_followups');
delete from public.report_registry where code in ('cases_by_department', 'cases_by_doctor', 'top_services', 'peak_hours', 'avg_case_value', 'discounts_by_employee', 'lost_followups');
drop function if exists public.report_lost_followups(date, date, uuid, jsonb);
drop function if exists public.report_discounts_by_employee(date, date, uuid, jsonb);
drop function if exists public.report_avg_case_value(date, date, uuid, jsonb);
drop function if exists public.report_peak_hours(date, date, uuid, jsonb);
drop function if exists public.report_top_services(date, date, uuid, jsonb);
drop function if exists public.report_cases_by_doctor(date, date, uuid, jsonb);
drop function if exists public.report_cases_by_department(date, date, uuid, jsonb);
drop function if exists public.report_case_breakdown(text, date, date, uuid, jsonb);
drop function if exists public.report_case_lines_f(date, date, uuid, jsonb);
commit;
