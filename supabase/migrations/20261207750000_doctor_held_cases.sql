-- «محجوز لحد ما المرضى يدفعوا» opens the held cases (owner 2026-12-07 via main chat 7; Dr. Dina's account showed «محجوز 500» with no
-- way to see which case: RX-256 of 3 Dec, the patient still owes 1,000). READ-ONLY: public.clinic_reception_doctor_payout keeps its
-- name, arguments, grants and every answer it gave; 'detail' only ADDS held_cases[] — the cases behind «held» (the same lines
-- clinic_finance.desk_held sums, so the list adds up to the figure on the screen):
--   * reception cases (clinic_finance.rx_dues of the doctor, not paid yet): invoice_id, source 'reception', reference RX-…, created_at,
--     fee (the doctor's fee held), patient_open (what the patient still owes), insurer_open + insurer, case (patient — file no),
--     service, reason: «المريض لسه ما دفعش» / «مستني شركة التأمين» / «المريض لسه ما دفعش ومستني شركة التأمين»;
--   * accounting invoices with a fee not fully paid: invoice_id, source 'finance', reference, created_at, fee, reason
--     «الفاتورة لسه ما اتدفعتش بالكامل».
-- Same access as 'detail' (the previous body runs first and does every check). NOT changed: payable / held / state / request /
-- approve / handover / receipt / limits / posting. The previous body is kept as clinic_finance.doctor_payout_before_held_cases
-- (revoked from public / anon / authenticated). Nothing removed.
-- Rollback: supabase/rollbacks/20261207750000_doctor_held_cases.rollback.sql
-- Live dry-run (rolled back): tests/doctor-held-cases-live-rollback.sql
do $$ begin
  if to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.rx_dues(text)') is null
     or to_regprocedure('clinic_finance.desk_held(text)') is null then
    raise exception 'مكونات حساب الطبيب غير موجودة'; end if;
  if to_regprocedure('clinic_finance.doctor_payout_before_held_cases(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the cases behind clinic_finance.desk_held(p_doctor), one row per invoice
create function clinic_finance.desk_held_cases(p_doctor text) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(x order by x->>'created_at'), '[]'::jsonb) from (
    select jsonb_build_object('invoice_id', i.id, 'source', 'finance', 'reference', i.reference, 'created_at', i.created_at, 'fee', f.fee,
             'case', i.description, 'service', i.description, 'patient_open', null, 'insurer_open', null, 'insurer', null,
             'reason', 'الفاتورة لسه ما اتدفعتش بالكامل') x
      from (select a.invoice_id, sum(a.delta) fee from clinic_finance.doctor_accruals a where a.doctor_key = p_doctor group by a.invoice_id having sum(a.delta) > 0) f
      join clinic_finance.invoices i on i.id = f.invoice_id and not i.voided
     where not clinic_finance.invoice_fully_paid(i.id)
    union all
    select jsonb_build_object('invoice_id', q.invoice_id, 'source', 'reception', 'reference', q.reference, 'created_at', q.created_at, 'fee', q.fee,
             'case', q.patient_ref, 'service', q.service, 'patient_open', q.patient_open, 'insurer_open', q.insurer_open, 'insurer', q.insurer,
             'reason', case when q.patient_open > 0 and q.insurer_open > 0 then 'المريض لسه ما دفعش ومستني شركة التأمين'
                            when q.insurer_open > 0 then 'مستني شركة التأمين' else 'المريض لسه ما دفعش' end)
      from clinic_finance.rx_dues(p_doctor) q where not q.paid) t
$$;
revoke all on function clinic_finance.desk_held_cases(text) from public, anon, authenticated;

alter function public.clinic_reception_doctor_payout(text, jsonb, uuid) rename to doctor_payout_before_held_cases;
alter function public.doctor_payout_before_held_cases(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.doctor_payout_before_held_cases(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare out jsonb; k text;
begin
  out := clinic_finance.doctor_payout_before_held_cases(p_action, p_payload, p_token);   -- every check and answer as before
  if p_action = 'detail' and jsonb_typeof(out) = 'object' then
    begin
      select pr.doctor_key into k from clinic_reception.providers pr where pr.id = nullif(p_payload->>'provider_id', '')::uuid;
    exception when others then k := null; end;
    out := out || jsonb_build_object('held_cases', case when k is null then '[]'::jsonb else clinic_finance.desk_held_cases(k) end);
  end if;
  return out;
end $$;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;
