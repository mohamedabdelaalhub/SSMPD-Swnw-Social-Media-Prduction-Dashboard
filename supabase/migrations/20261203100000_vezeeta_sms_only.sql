-- «فيزيتا شامل» = the Vezeeta SMS only, on every path (owner complaint 2026-12-04: «فيزيتا شامل» has NO physical card — it was agreed
-- to drop the card option and paste the message instead; in «تعديل الحجز» the reception was still asked for the card and got stuck).
-- The screens no longer show card number / valid-until / card photo for kind 'vezeeta'; one «الصق رسالة فيزيتا (SMS)» box sends
-- discount_proof_text everywhere (book / walk-in / reschedule / «خصم على الحجز» / «خصم على الزيارة»). On top of 20261126190000:
--   * set_booking_discount (book / walk-in / reschedule / «خصم على الحجز»): a 'vezeeta' save with neither a message nor a card
--     KEEPS the booking's saved «فيزيتا شامل» discount (old card rows stay as they are when the booking is edited); on a booking
--     without one it is refused with «الصق رسالة فيزيتا (SMS)» instead of «رقم كارت فيزيتا شامل إجباري».
--   * order_discount («خصم على الزيارة», after arrival, before collection) now takes the pasted message too: validated by
--     clinic_reception.vezeeta_sms_ok against the VISIT's patient (Shamel + the patient's phone + Hadayek El-Ahram), 40%,
--     auto-approved, labelled «خصم الحجز: فيزيتا شامل — رسالة فيزيتا (بعد الوصول)», proof stored with who / when.
--   * appointments_discount_complete: a 'vezeeta' row is complete with the card (number + valid until + photo, old rows) OR the
--     message (≥ 20 characters) — the message no longer needs the card placeholders (they are still written, harmless).
--   * The card path is still ACCEPTED by the server (old clients / old rows) — only the screens dropped it. Other kinds unchanged.
-- Wrappers: previous bodies kept as clinic_reception.set_booking_discount_before_vezeeta_sms_only and
-- clinic_reception.order_discount_before_vezeeta_sms_only. Rollback: supabase/rollbacks/20261203100000_vezeeta_sms_only.rollback.sql
do $$ begin
  if to_regprocedure('clinic_reception.set_booking_discount_before_vezeeta_sms(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.vezeeta_sms_ok(text,uuid)') is null
     or to_regprocedure('clinic_reception.order_discount(uuid,uuid,jsonb,uuid)') is null then
    raise exception 'طبّق 20261126190000 (رسالة فيزيتا) الأول'; end if;
  if to_regprocedure('clinic_reception.set_booking_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
begin;

alter table clinic_reception.appointments drop constraint appointments_discount_complete;
alter table clinic_reception.appointments add constraint appointments_discount_complete check (
  discount_kind is null
  or (discount_kind = 'syndicate' and discount_percent is not null and discount_org_type is not null
      and length(btrim(coalesce(discount_org_name, ''))) >= 2 and length(btrim(coalesce(discount_card_no, ''))) >= 2
      and discount_card_expiry is not null and length(coalesce(discount_card_path, '')) > 3)
  or (discount_kind = 'special' and discount_percent is not null and length(btrim(coalesce(discount_reason, ''))) >= 3)
  or (discount_kind = 'vezeeta' and discount_percent = 40
      and (length(btrim(coalesce(discount_proof_text, ''))) >= 20
           or (length(btrim(coalesce(discount_card_no, ''))) >= 2 and discount_card_expiry is not null
               and length(coalesce(discount_card_path, '')) > 3)))
  or (discount_kind = 'family' and discount_percent between 10 and 50)
  or (discount_kind = 'staff' and discount_percent is not null and discount_staff_id is not null and length(btrim(coalesce(discount_reason, ''))) >= 3));

-- booking side: book / walk-in / reschedule / «خصم على الحجز»
alter function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) rename to set_booking_discount_before_vezeeta_sms_only;
revoke all on function clinic_reception.set_booking_discount_before_vezeeta_sms_only(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.set_booking_discount(p_workspace uuid, p_appointment uuid, p jsonb, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap record;
begin
  if nullif(btrim(coalesce(p->>'discount_kind', '')), '') is distinct from 'vezeeta'
     or nullif(btrim(coalesce(p->>'discount_proof_text', '')), '') is not null
     or length(btrim(coalesce(p->>'discount_card_no', ''))) >= 2 then
    perform clinic_reception.set_booking_discount_before_vezeeta_sms_only(p_workspace, p_appointment, p, p_me);
    return;
  end if;
  -- «فيزيتا شامل» with neither the message nor a card
  select a.status, a.discount_kind into ap from clinic_reception.appointments a where a.id = p_appointment and a.workspace_id = p_workspace;
  if not found then raise exception 'الحجز مش موجود'; end if;
  if ap.discount_kind = 'vezeeta' then
    if ap.status <> 'booked' then raise exception 'الخصم بيتعدّل قبل وصول المريض بس'; end if;
    return;   -- editing the booking keeps its saved «فيزيتا شامل» proof (message or an old card) as it is
  end if;
  raise exception 'الصق رسالة فيزيتا (SMS) — «فيزيتا شامل» مالوش كارت، الإثبات هو الرسالة';
end $$;
revoke all on function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;

-- visit side: «خصم على الزيارة» (after arrival, before execution / collection)
alter function clinic_reception.order_discount(uuid, uuid, jsonb, uuid) rename to order_discount_before_vezeeta_sms_only;
revoke all on function clinic_reception.order_discount_before_vezeeta_sms_only(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.order_discount(p_workspace uuid, p_order uuid, p jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o record; t text; res jsonb; od record;
begin
  if nullif(btrim(coalesce(p->>'discount_kind', '')), '') is distinct from 'vezeeta'
     or length(btrim(coalesce(p->>'discount_card_no', ''))) >= 2 then
    return clinic_reception.order_discount_before_vezeeta_sms_only(p_workspace, p_order, p, p_me);
  end if;
  if nullif(btrim(coalesce(p->>'discount_proof_text', '')), '') is null then
    raise exception 'الصق رسالة فيزيتا (SMS) — «فيزيتا شامل» مالوش كارت، الإثبات هو الرسالة'; end if;
  select ord.id, v.patient_id, v.appointment_id into o from clinic_reception.orders ord join clinic_reception.visits v on v.id = ord.visit_id
   where ord.id = p_order and ord.workspace_id = p_workspace;
  if not found then raise exception 'الخدمة مش موجودة'; end if;
  t := clinic_reception.vezeeta_sms_ok(p->>'discount_proof_text', o.patient_id);
  -- the existing path (one discount per visit, ordered only, no package / offer, shift guard via the command) as a 30% «خاص»,
  -- then relabelled «فيزيتا شامل» 40% — the same pattern as «خصم العاملين» (20261126170000)
  res := clinic_reception.order_discount_before_vezeeta_sms_only(p_workspace, p_order,
    (p - 'discount_proof_text' - 'discount_card_no' - 'discount_card_expiry' - 'discount_card_path')
      || jsonb_build_object('discount_kind', 'special', 'discount_reason', 'فيزيتا شامل — رسالة فيزيتا', 'discount_percent', '30'), p_me);
  if o.appointment_id is not null then
    update clinic_reception.appointments set discount_kind = 'vezeeta', discount_percent = 40, discount_reason = null,
        discount_org_type = null, discount_org_name = null, discount_card_no = 'رسالة فيزيتا', discount_card_expiry = date '9999-12-31',
        discount_card_path = null, discount_staff_id = null, discount_proof_text = t, discount_proof_by = p_me, discount_proof_at = now()
     where id = o.appointment_id;
  end if;
  update clinic_reception.discount_requests set reason = replace(reason, 'خصم الحجز: خصم خاص — فيزيتا شامل', 'خصم الحجز: فيزيتا شامل'), percent = 40
   where order_id = p_order and reason like 'خصم الحجز: خصم خاص — فيزيتا شامل — رسالة فيزيتا%';
  update clinic_reception.orders set discount = 40 where id = p_order and (res->>'status') = 'approved';
  select price, quantity into od from clinic_reception.orders where id = p_order;
  return res || jsonb_build_object('percent', 40, 'net', round(od.price * od.quantity * 0.6, 2));
end $$;
revoke all on function clinic_reception.order_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';
commit;
