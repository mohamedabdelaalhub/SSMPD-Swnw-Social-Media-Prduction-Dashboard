-- Rollback of 20261218240000_credit_note_voided.sql — exact: the two triggers and their function are dropped. No data is touched.
begin;
set local lock_timeout = '5s';
drop trigger trg_credit_note_void_review on clinic_reception.requests;
drop trigger trg_000_credit_note_void_file on clinic_reception.requests;
drop function clinic_reception.credit_note_void_guard();
commit;
