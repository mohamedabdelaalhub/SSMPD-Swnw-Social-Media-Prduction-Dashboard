-- Rollback of 20261130320000_main_custody.sql. Shifts already closed / opened by a custody take stay as ordinary closed / open main shifts
-- (history, reviews, cash cases); only the new function and its log go away.
begin;
set local lock_timeout = '5s';
drop function if exists public.clinic_finance_main_custody(text, jsonb, uuid);
drop table if exists clinic_finance.main_custody_log;
commit;
