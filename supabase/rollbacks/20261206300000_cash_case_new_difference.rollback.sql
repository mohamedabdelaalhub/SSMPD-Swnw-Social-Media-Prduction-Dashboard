-- Rollback of 20261206300000_cash_case_new_difference.sql: cases are recorded with the caller's amount again. Cases written while the
-- trigger was on keep their (per-shift) amounts.
begin;
set local lock_timeout = '5s';
do $$ begin if to_regprocedure('clinic_finance.cash_case_new_difference()') is null then raise exception 'الملف مش متطبق'; end if; end $$;
drop trigger cash_case_new_difference on clinic_finance.cash_cases;
drop function clinic_finance.cash_case_new_difference();
drop function clinic_finance.shift_own_difference(uuid);
commit;
