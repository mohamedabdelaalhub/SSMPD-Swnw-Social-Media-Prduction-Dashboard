-- «صلّح اعتماد صرف الدكاترة» (owner 2026-12-04) — APPLIED ON LIVE 2026-12-04 18:42Z by main chat 7 (hotfix); this file records it.
-- Approving a CASH doctor payout failed with a duplicate key on doctor_paid_reference: every cash payout of the day gets the reference
-- «نقدي-DD-MM-YYYY» (the «مرجع السداد» prefill in finance-doctors.js / finance-doctor-dues.js), so the second approved cash payout of
-- the same day collided. A cash reference is a label, not a bank / transfer number, so cash is taken out of both unique indexes.
-- Bank / InstaPay references stay unique exactly as before (instapay and bank share one namespace).
-- Index-only change: no table, row, function or grant touched.
-- Rollback: supabase/rollbacks/20261204235500_cash_payout_reference_not_unique.rollback.sql
begin;

drop index if exists clinic_finance.doctor_paid_reference;
create unique index doctor_paid_reference on clinic_finance.doctor_payouts (method, reference) where status = 'approved' and method <> 'cash';
drop index if exists clinic_finance.finance_doctor_bank_reference;
create unique index finance_doctor_bank_reference on clinic_finance.doctor_payouts ((case when method = 'instapay' then 'bank' else method end), reference) where status = 'approved' and method <> 'cash';

commit;
