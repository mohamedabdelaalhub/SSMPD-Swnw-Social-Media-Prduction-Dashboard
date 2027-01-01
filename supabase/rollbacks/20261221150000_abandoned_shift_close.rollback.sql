-- Rollback of 20261221150000_abandoned_shift_close.sql — exact: the one new function is dropped. Nothing else was changed by it.
-- Shifts already closed by it stay closed (their audit rows «shift_abandoned_close» stay as history).
begin;
set local lock_timeout = '5s';
drop function if exists public.clinic_finance_close_abandoned_shift(uuid, text);
notify pgrst, 'reload schema';
commit;
