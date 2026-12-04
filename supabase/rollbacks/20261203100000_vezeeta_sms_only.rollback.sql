-- Rollback of 20261203100000_vezeeta_sms_only.sql. Every row it can write still carries the card placeholders («رسالة فيزيتا»,
-- 9999-12-31), so the 20261126190000 constraint fits them again; applied order discounts stay as they are.
begin;
do $$ begin
  if to_regprocedure('clinic_reception.set_booking_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)') is null then raise exception 'not applied'; end if;
end $$;
drop function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid);
alter function clinic_reception.set_booking_discount_before_vezeeta_sms_only(uuid, uuid, jsonb, uuid) rename to set_booking_discount;
revoke all on function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
drop function clinic_reception.order_discount(uuid, uuid, jsonb, uuid);
alter function clinic_reception.order_discount_before_vezeeta_sms_only(uuid, uuid, jsonb, uuid) rename to order_discount;
revoke all on function clinic_reception.order_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
alter table clinic_reception.appointments drop constraint appointments_discount_complete;
alter table clinic_reception.appointments add constraint appointments_discount_complete check (
  discount_kind is null
  or (discount_kind = 'syndicate' and discount_percent is not null and discount_org_type is not null
      and length(btrim(coalesce(discount_org_name, ''))) >= 2 and length(btrim(coalesce(discount_card_no, ''))) >= 2
      and discount_card_expiry is not null and length(coalesce(discount_card_path, '')) > 3)
  or (discount_kind = 'special' and discount_percent is not null and length(btrim(coalesce(discount_reason, ''))) >= 3)
  or (discount_kind = 'vezeeta' and discount_percent = 40 and length(btrim(coalesce(discount_card_no, ''))) >= 2
      and discount_card_expiry is not null and (length(coalesce(discount_card_path, '')) > 3 or length(coalesce(discount_proof_text, '')) >= 20))
  or (discount_kind = 'family' and discount_percent between 10 and 50)
  or (discount_kind = 'staff' and discount_percent is not null and discount_staff_id is not null and length(btrim(coalesce(discount_reason, ''))) >= 3));
notify pgrst, 'reload schema';
commit;
