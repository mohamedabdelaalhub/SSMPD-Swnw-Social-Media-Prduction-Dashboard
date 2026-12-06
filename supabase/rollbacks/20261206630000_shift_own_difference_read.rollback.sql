-- Rollback of 20261206630000_shift_own_difference_read.sql (read-only function; nothing else to restore).
begin;
drop function if exists public.clinic_finance_own_differences(uuid[]);
commit;
