-- Rollback of 20261205280000_ui_usage_counts.sql: drops the read-only counts function. ui_usage_daily is untouched.
begin;
drop function if exists public.ui_usage_counts(text[], integer);
notify pgrst, 'reload schema';
commit;
