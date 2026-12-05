-- Rollback for 20261205380000_dept_net_month.sql (read-only functions; nothing else to undo). Drop HR's callers first if they exist.
begin;
drop function clinic_finance.dept_net_month(date);
drop function clinic_finance.order_direct_costs(uuid);
commit;
