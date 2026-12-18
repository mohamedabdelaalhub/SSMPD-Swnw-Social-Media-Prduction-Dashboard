-- Rollback of 20261216130000_social_cases_lists.sql: read-only functions only, no data touched. report_social_cases (the summary) stays.
begin;
drop function if exists public.report_social_cases_detail(date, date, uuid);
drop function if exists clinic_reception.social_case_cohort(date, date, uuid);
commit;
