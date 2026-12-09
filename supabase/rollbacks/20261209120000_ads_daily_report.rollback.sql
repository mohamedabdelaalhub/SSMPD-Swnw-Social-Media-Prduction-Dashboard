-- Rollback for 20261209120000_ads_daily_report.sql: the only object it adds is this read-only function.
begin;
drop function if exists public.ads_daily_report(date, jsonb);
notify pgrst, 'reload schema';
commit;
