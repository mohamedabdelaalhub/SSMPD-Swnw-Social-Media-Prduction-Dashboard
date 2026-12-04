-- Rollback of 20261204235500_cash_payout_reference_not_unique.sql: the original indexes (20261017010341 / 20261017015715).
-- NOTE: fails while two approved CASH payouts share a reference (e.g. two «نقدي-DD-MM-YYYY» of one day) — that is the bug the
-- migration fixed; rename one of them first if a rollback is really needed.
begin;
drop index if exists clinic_finance.doctor_paid_reference;
create unique index doctor_paid_reference on clinic_finance.doctor_payouts (method, reference) where status = 'approved';
drop index if exists clinic_finance.finance_doctor_bank_reference;
create unique index finance_doctor_bank_reference on clinic_finance.doctor_payouts ((case when method = 'instapay' then 'bank' else method end), reference) where status = 'approved';
commit;
