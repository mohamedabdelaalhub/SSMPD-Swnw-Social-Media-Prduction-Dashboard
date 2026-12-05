-- Rollback of 20261205320000_leads_dashboard_period.sql (read-only function; no data was changed).
begin;
drop function if exists public.leads_dashboard_kpis(date, date);
notify pgrst, 'reload schema';
commit;
