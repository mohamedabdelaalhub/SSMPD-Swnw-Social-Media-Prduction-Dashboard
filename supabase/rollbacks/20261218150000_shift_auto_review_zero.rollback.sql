-- Rollback of 20261218150000_shift_auto_review_zero.sql — exact: both functions get their saved 20261218020000 bodies back, the saved
-- table goes. Shifts it already closed stay 'reviewed' (audit auto=true), the same state a manual «مراجعة» leaves.
begin;
set local lock_timeout = '5s';
do $$ declare d text; begin
  for d in select def from clinic_finance.shift_auto_review_zero_saved loop execute d; end loop;
end $$;
revoke all on function clinic_finance.shift_auto_review(uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_finance.shift_auto_review_submit() from public, anon, authenticated;
drop table clinic_finance.shift_auto_review_zero_saved;
commit;
