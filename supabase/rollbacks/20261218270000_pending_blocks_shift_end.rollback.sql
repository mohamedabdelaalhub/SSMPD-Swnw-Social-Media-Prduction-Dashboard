-- Rollback of 20261218270000_pending_blocks_shift_end.sql — exact: the untouched body gets its name back. No data is touched.
begin;
set local lock_timeout = '5s';
drop function clinic_finance.has_pending_shift(uuid);
alter function clinic_finance.has_pending_shift_before_vouchers(uuid) rename to has_pending_shift;
revoke all on function clinic_finance.has_pending_shift(uuid) from public, anon, authenticated;
commit;
