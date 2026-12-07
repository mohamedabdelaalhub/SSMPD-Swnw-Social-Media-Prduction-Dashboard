-- Payout cap counts the reception's held fees too (owner 2026-12-07 via main chat 7, «اعملها PR لوحده كحماية تقفل الثغرة بس»).
-- Dr. Dina on live: balance 2,040, the reception case RX-256 still waits for the patient (fee 500 held), so «حساب الطبيب» pays 1,540 —
-- but the accounting payout (public.clinic_finance_doctor_command 'payout', also behind clinic_finance_doctor_payout_invoices / _partial)
-- capped at balance − clinic_finance.doctor_held_fees, and doctor_held_fees counted accounting invoices only → 2,040 was accepted.
-- TIGHTEN ONLY: clinic_finance.doctor_held_fees(doctor) = what it was + the doctor's reception fees on invoices not fully paid yet
-- (clinic_finance.desk_rx_fees … where not paid — the same lines «محجوز» shows on the desk). Every cap that reads it gets lower or stays:
--   * the create check in public.clinic_finance_doctor_command('payout') (balance − held − pending),
--   * clinic_finance.doctor_payable_now (the approval re-check and the reception desk request / approval checks),
--   * the doctors list «held» figure.
-- Nothing else changes; no amount can go up. Rename-wrap: the previous body is kept as clinic_finance.doctor_held_fees_before_rx.
-- Rollback: supabase/rollbacks/20261207760000_payout_cap_reception_held.rollback.sql
-- Live dry-run (rolled back): tests/payout-cap-reception-held-live-rollback.sql
do $$ begin
  if to_regprocedure('clinic_finance.doctor_held_fees(text)') is null or to_regprocedure('clinic_finance.desk_rx_fees(text)') is null then
    raise exception 'مكونات صرف الأطباء غير موجودة'; end if;
  if to_regprocedure('clinic_finance.doctor_held_fees_before_rx(text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter function clinic_finance.doctor_held_fees(text) rename to doctor_held_fees_before_rx;
revoke all on function clinic_finance.doctor_held_fees_before_rx(text) from public, anon, authenticated;

create function clinic_finance.doctor_held_fees(p_key text) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.doctor_held_fees_before_rx(p_key)
       + coalesce((select sum(r.fee) from clinic_finance.desk_rx_fees(p_key) r where not r.paid), 0)
$$;
revoke all on function clinic_finance.doctor_held_fees(text) from public, anon, authenticated;
