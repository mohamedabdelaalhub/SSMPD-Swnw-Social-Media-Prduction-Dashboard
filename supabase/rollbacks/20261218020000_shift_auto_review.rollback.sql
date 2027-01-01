-- Rollback of 20261218020000_shift_auto_review.sql — exact: drops the three triggers and four functions. Shifts it already closed stay
-- 'reviewed' (their audit rows say «اتقفلت تلقائي بعد الاستلام», auto=true) — the same state a manual «مراجعة» would have left.
begin;
set local lock_timeout = '5s';
drop trigger if exists zz_shift_auto_review on clinic_finance.peer_handovers;
drop trigger if exists zz_shift_auto_review on clinic_finance.treasury_transfers;
drop trigger if exists zz_shift_auto_review on clinic_finance.shifts;
drop function if exists clinic_finance.shift_auto_review_peer();
drop function if exists clinic_finance.shift_auto_review_transfer();
drop function if exists clinic_finance.shift_auto_review_submit();
drop function if exists clinic_finance.shift_auto_review(uuid, uuid);
commit;
