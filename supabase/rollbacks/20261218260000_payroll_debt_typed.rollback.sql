-- Rollback of 20261218260000_payroll_debt_typed.sql — exact: the business command gets its untouched body back under its public name and
-- grants; the read RPC and the helper are dropped. No data is touched.
begin;
set local lock_timeout = '5s';
drop function public.clinic_finance_payroll_debt(text, date);
drop function public.clinic_finance_business_command(text, jsonb, uuid);
alter function clinic_finance.business_command_before_debt_typed(text, jsonb, uuid) set schema public;
alter function public.business_command_before_debt_typed(text, jsonb, uuid) rename to clinic_finance_business_command;
revoke all on function public.clinic_finance_business_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_business_command(text, jsonb, uuid) to authenticated;
drop function clinic_finance.payroll_debt_open(uuid);
commit;
