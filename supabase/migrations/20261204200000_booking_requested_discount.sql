-- «فيزيتا شامل» asked on the website (owner 2026-12-04 «موافق على فيزيتا والتعديل»): a website booking can say the patient
-- wants the «فيزيتا شامل» discount (40%). It only REACHES reception — nothing is applied without reception confirming.
--   * requested_discount text, nullable, only 'vezeeta', on public.customer_bookings and clinic_reception.fallback_bookings.
--   * booking-sync-ingest (edge function) copies body.requested_discount into customer_bookings (any other value -> 400).
--   * clinic_reception.fallback_api: outer wrapper (previous body kept as fallback_api_before_vezeeta_request). op 'book' with a
--     requested_discount other than 'vezeeta' -> {ok:false,error:'invalid_requested_discount'} BEFORE anything is parked; after a
--     successful book the value is stored on the parked row. Every other op / payload is passed through untouched.
--   * clinic_reception.fallback_row: outer wrapper (previous body kept as fallback_row_before_vezeeta_request) adds requested_discount
--     to the row the reception list reads.
-- Reception sees «طالب فيزيتا شامل 40% — اطلب رسالة فيزيتا»; on «✓ أكدت مع المريض» the «فيزيتا شامل» booking discount is pre-selected
-- and saved through the EXISTING clinic_reception_command 'booking_discount' -> clinic_reception.set_booking_discount (proof = the
-- pasted Vezeeta SMS, 20261203100000). Reception can untick it; nothing here changes a price or a discount by itself.
-- Rollback: supabase/rollbacks/20261204200000_booking_requested_discount.rollback.sql
begin;
do $$ begin
  if to_regclass('public.customer_bookings') is null or to_regclass('clinic_reception.fallback_bookings') is null then
    raise exception 'جداول الحجز غير موجودة'; end if;
  if to_regprocedure('clinic_reception.fallback_api_before_payer(text,jsonb)') is null then raise exception 'طبّق 20261127260000 الأول'; end if;
  if to_regprocedure('clinic_reception.set_booking_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)') is null then
    raise exception 'طبّق 20261203100000 (رسالة فيزيتا بس) الأول'; end if;
  if to_regprocedure('clinic_reception.fallback_api_before_vezeeta_request(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table public.customer_bookings
  add column requested_discount text check (requested_discount is null or requested_discount = 'vezeeta');
alter table clinic_reception.fallback_bookings
  add column requested_discount text check (requested_discount is null or requested_discount = 'vezeeta');

alter function clinic_reception.fallback_row(clinic_reception.fallback_bookings) rename to fallback_row_before_vezeeta_request;
revoke all on function clinic_reception.fallback_row_before_vezeeta_request(clinic_reception.fallback_bookings) from public, anon, authenticated;
create function clinic_reception.fallback_row(f clinic_reception.fallback_bookings) returns jsonb language sql stable
security definer set search_path = pg_catalog, public as $$
  select clinic_reception.fallback_row_before_vezeeta_request(f) || jsonb_build_object('requested_discount', f.requested_discount)
$$;
revoke all on function clinic_reception.fallback_row(clinic_reception.fallback_bookings) from public, anon, authenticated;

alter function clinic_reception.fallback_api(text, jsonb) rename to fallback_api_before_vezeeta_request;
revoke all on function clinic_reception.fallback_api_before_vezeeta_request(text, jsonb) from public, anon, authenticated;
create function clinic_reception.fallback_api(p_op text, p jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; rd text; rid text;
begin
  p := coalesce(p, '{}');
  rd := nullif(btrim(coalesce(p->>'requested_discount', '')), '');
  if p_op <> 'book' or rd is null then return clinic_reception.fallback_api_before_vezeeta_request(p_op, p); end if;
  if rd <> 'vezeeta' then return jsonb_build_object('ok', false, 'error', 'invalid_requested_discount'); end if;
  rid := nullif(trim(p->>'booking_request_id'), '');
  r := clinic_reception.fallback_api_before_vezeeta_request(p_op, p);
  if coalesce((r->>'ok')::boolean, false) and rid is not null then
    update clinic_reception.fallback_bookings set requested_discount = 'vezeeta' where booking_request_id = rid;
  end if;
  return r;
end $$;
revoke all on function clinic_reception.fallback_api(text, jsonb) from public, anon, authenticated;

notify pgrst, 'reload schema';
commit;
