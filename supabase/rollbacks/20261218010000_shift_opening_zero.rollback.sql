-- Rollback of 20261218010000_shift_opening_zero.sql — exact: drops the trigger and its function. Shifts opened while it was active keep
-- opening_book 0 (that is the correct value); nothing else was changed by the migration.
begin;
set local lock_timeout = '5s';
drop trigger if exists ab_shift_opening_zero on clinic_finance.shifts;
drop function if exists clinic_finance.shift_opening_zero();
commit;
