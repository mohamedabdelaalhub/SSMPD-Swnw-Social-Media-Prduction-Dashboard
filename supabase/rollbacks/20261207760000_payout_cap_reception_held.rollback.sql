-- Rollback of 20261207760000_payout_cap_reception_held.sql: doctor_held_fees counts accounting invoices only again.
begin;
drop function if exists clinic_finance.doctor_held_fees(text);
alter function clinic_finance.doctor_held_fees_before_rx(text) rename to doctor_held_fees;
revoke all on function clinic_finance.doctor_held_fees(text) from public, anon, authenticated;
commit;
