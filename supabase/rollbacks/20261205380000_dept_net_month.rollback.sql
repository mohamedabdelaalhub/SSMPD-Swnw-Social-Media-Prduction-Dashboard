-- Rollback for 20261205380000_dept_net_month.sql (read-only functions; nothing else to undo). Drop HR's callers first if they exist.
begin;
drop function clinic_finance.dept_net_month(date);
drop function clinic_finance.order_direct_costs(uuid);
drop function public.clinic_finance_fixed_overhead(text, jsonb);
drop table clinic_finance.monthly_fixed_overhead;   -- snapshot it first if the amounts must be kept
commit;
