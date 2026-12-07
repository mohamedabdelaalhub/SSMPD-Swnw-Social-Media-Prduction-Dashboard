-- Rollback of 20261207750000_doctor_held_cases.sql: the previous public.clinic_reception_doctor_payout and clinic_finance.doctor_dues come back unchanged.
begin;
drop function if exists public.clinic_reception_doctor_payout(text, jsonb, uuid);
alter function clinic_finance.doctor_payout_before_held_cases(text, jsonb, uuid) set schema public;
alter function public.doctor_payout_before_held_cases(text, jsonb, uuid) rename to clinic_reception_doctor_payout;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;
drop function if exists clinic_finance.desk_held_cases(text);
drop function if exists clinic_finance.desk_overpaid_cases(text);
drop function if exists clinic_finance.desk_not_today(text);
drop function if exists clinic_finance.doctor_dues(text, date, date);
alter function clinic_finance.doctor_dues_before_overpaid(text, date, date) rename to doctor_dues;
revoke all on function clinic_finance.doctor_dues(text, date, date) from public, anon, authenticated;
commit;
