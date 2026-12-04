-- Rollback of 20261205200000_doctor_partial_payout.sql: drops the 4 added functions. Payouts already requested through the partial
-- path stay valid ordinary payouts (their doctor_payout_invoices / desk_payout_rx rows are the normal tables; the rest of a cut
-- reception invoice stays payable).
begin;
drop function public.clinic_finance_doctor_payout_receipt(uuid);
drop function public.clinic_finance_doctor_payout_partial(text, uuid[], numeric, numeric, numeric, text, uuid, text, date, date, uuid);
drop function public.clinic_finance_doctor_payout_cash(uuid);
drop function clinic_finance.payout_cash(uuid);
notify pgrst, 'reload schema';
commit;
