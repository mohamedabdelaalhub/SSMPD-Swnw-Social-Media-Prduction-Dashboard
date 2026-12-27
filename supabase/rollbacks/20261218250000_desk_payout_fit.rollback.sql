-- Rollback of 20261218250000_desk_payout_fit.sql — exact: the trigger and its function are dropped. Links already fitted at approval
-- stay as written (they match the approved amounts).
begin;
set local lock_timeout = '5s';
drop trigger ab_desk_payout_fit on clinic_finance.doctor_payouts;
drop function clinic_finance.desk_payout_fit();
commit;
