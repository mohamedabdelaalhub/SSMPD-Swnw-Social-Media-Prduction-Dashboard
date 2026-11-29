-- Owner 2026-11-29 (via main chat 7): «موافق إن السيستم يفتكر رقم الكارنيه ونسبة التحمّل لكل مريض مع كل عقد، ويملاهم لوحده في الحجز الجاي».
-- Patient share differs by card (5–25 %, some cards none) for every insurer, so reception types «رقم الكوبون / الكارنيه» and
-- «نسبة تحمّل الجهة ٪» on every contract booking (20261123070000). Nothing new is stored: the appointments already keep both
-- (payer_coupon_no, payer_coverage_percent). This read-only RPC returns, per contract, the values of the patient's most recent
-- contract booking (the one entered last), and the booking form pre-fills them (still editable; reception confirms them against the card).
--   public.clinic_reception_payer_last_cards(workspace, patient) → {"<contract_id>": {coupon_no, coverage_percent, day}}
-- Same access as the payer options (clinic_reception.access(workspace,'view')); only that workspace's appointments of that patient.
-- No price, no claim and no stored value changes. Rollback: supabase/rollbacks/20261129200000_payer_card_memory.rollback.sql
begin;
create or replace function public.clinic_reception_payer_last_cards(p_workspace uuid, p_patient uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  perform clinic_reception.access(p_workspace, 'view');
  if p_patient is null then return '{}'::jsonb; end if;
  select coalesce(jsonb_object_agg(x.payer_contract_id, jsonb_build_object('coupon_no', x.payer_coupon_no,
           'coverage_percent', x.payer_coverage_percent, 'day', (x.starts_at at time zone 'Africa/Cairo')::date)), '{}'::jsonb) into r
    from (select distinct on (a.payer_contract_id) a.payer_contract_id, a.payer_coupon_no, a.payer_coverage_percent, a.starts_at
            from clinic_reception.appointments a
           where a.workspace_id = p_workspace and a.patient_id = p_patient and a.payer_kind = 'contract'
             and a.payer_contract_id is not null and btrim(coalesce(a.payer_coupon_no, '')) <> '' and a.payer_coverage_percent is not null
           order by a.payer_contract_id, a.payer_at desc nulls last, a.starts_at desc) x;
  return r;
end $$;
revoke all on function public.clinic_reception_payer_last_cards(uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_payer_last_cards(uuid, uuid) to authenticated;
commit;
