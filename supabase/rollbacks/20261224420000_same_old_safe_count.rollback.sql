-- Exact rollback of 20261224420000_same_old_safe_count.sql. Audit rows already written stay.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop trigger if exists ac_safe_same_old_count on clinic_finance.shifts;
drop function if exists clinic_finance.safe_same_old_count();
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
