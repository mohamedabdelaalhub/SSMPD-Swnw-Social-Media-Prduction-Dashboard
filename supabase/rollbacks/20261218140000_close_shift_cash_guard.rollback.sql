-- Rollback of 20261218140000_close_shift_cash_guard.sql — exact: the wrapper is dropped and the saved function goes back to its public
-- name, schema and grants (as 20261207100000 left them).
begin;
set local lock_timeout = '5s';
drop function public.clinic_finance_close_shift(uuid, jsonb, text);
alter function clinic_finance.close_shift_before_cash_guard(uuid, jsonb, text) set schema public;
alter function public.close_shift_before_cash_guard(uuid, jsonb, text) rename to clinic_finance_close_shift;
revoke all on function public.clinic_finance_close_shift(uuid, jsonb, text) from public, anon;
grant execute on function public.clinic_finance_close_shift(uuid, jsonb, text) to authenticated;
commit;
