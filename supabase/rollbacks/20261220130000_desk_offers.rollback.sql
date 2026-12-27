-- Rollback of 20261220130000_desk_offers.sql — restores the exact New-Year bodies saved at apply time, the two rename-wrappers, the
-- campaign row of the New-Year chip, the check constraints; drops every offer function / column / row.
-- Data: a booking made with the converted chip goes back to 'new_year' (same percent); a booking made with any other offer becomes a
-- «خصم خاص» with the offer's label as its reason (same percent) — nothing is lost. Lines already discounted keep their discount and label.
-- The price list a1502b18 is not touched by the migration nor by this rollback.
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.offer_saved_defs') is null or (select count(*) from clinic_reception.offer_saved_defs) <> 5
     or to_regprocedure('clinic_reception.set_booking_discount_before_offers(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.order_discount_before_offers(uuid,uuid,jsonb,uuid)') is null then
    raise exception '20261220130000 مش متطبق بالشكل المتوقع'; end if;
end $$;

-- data first (the constraints below accept only the old kinds)
update clinic_reception.appointments set discount_kind = 'new_year' where discount_kind = 'offer' and discount_campaign = 'new_year_2027';
update clinic_reception.appointments set discount_kind = 'special', discount_reason = left(coalesce(nullif(btrim(discount_label), ''), 'عرض'), 300),
    discount_campaign = null, discount_label = null
 where discount_kind = 'offer';

-- the wrappers
drop function public.clinic_reception_offers_manage(text, jsonb);
drop function public.clinic_reception_offers_for(uuid, uuid, uuid, uuid, date);
drop function public.clinic_reception_offers_list(uuid);
drop function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid);
alter function clinic_reception.set_booking_discount_before_offers(uuid, uuid, jsonb, uuid) rename to set_booking_discount;
revoke all on function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
drop function clinic_reception.order_discount(uuid, uuid, jsonb, uuid);
alter function clinic_reception.order_discount_before_offers(uuid, uuid, jsonb, uuid) rename to order_discount;
revoke all on function clinic_reception.order_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;

-- the exact bodies saved at apply time
do $$ declare r record; begin
  for r in select name, def from clinic_reception.offer_saved_defs loop execute r.def; execute format('revoke all on function %s from public, anon, authenticated', r.name); end loop;
end $$;

drop function clinic_reception.desk_offer_json(clinic_reception.desk_discount_campaigns, date);
drop function clinic_reception.desk_offer_manager();
drop function clinic_reception.desk_offer_audit(uuid, uuid, uuid, jsonb);
drop function clinic_reception.desk_offer_label(text, numeric);
drop function clinic_reception.desk_offer_refusal(jsonb);
drop function clinic_reception.desk_offer_check(text, uuid, uuid, uuid, uuid, date);
drop function clinic_reception.desk_offer_patient_out(text, uuid, date);
drop function clinic_reception.desk_offer_visits(uuid, date);
drop function clinic_reception.desk_offer_percent(text, uuid);
drop function clinic_reception.desk_offer_service_out(text, uuid, uuid);

-- the campaign rows: the chip back to the New-Year kind (its label), every other offer removed
delete from clinic_reception.desk_discount_campaigns where discount_kind = 'offer' and code <> 'new_year_2027';
update clinic_reception.desk_discount_campaigns set discount_kind = 'new_year', label_ar = 'خصم رأس السنة' where code = 'new_year_2027';
alter table clinic_reception.desk_discount_campaigns drop constraint desk_offer_complete;
alter table clinic_reception.desk_discount_campaigns drop constraint desk_discount_campaigns_discount_kind_check;
alter table clinic_reception.desk_discount_campaigns add constraint desk_discount_campaigns_discount_kind_check check (discount_kind in ('new_year'));
alter table clinic_reception.desk_discount_campaigns drop column offer_percent, drop column dept_percents, drop column scope_service_codes,
  drop column scope_providers, drop column excluded_service_codes, drop column segment, drop column segment_min_visits, drop column segment_department,
  drop column description, drop column source, drop column created_by, drop column ended_at, drop column ended_by;

alter table clinic_reception.appointments drop constraint appointments_discount_kind_check;
alter table clinic_reception.appointments add constraint appointments_discount_kind_check
  check (discount_kind in ('syndicate', 'special', 'vezeeta', 'family', 'staff', 'new_year'));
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
  or (discount_kind = 'staff' and discount_percent is not null and discount_staff_id is not null and length(btrim(coalesce(discount_reason, ''))) >= 3)
  or (discount_kind = 'new_year' and discount_percent > 0 and discount_percent <= 100 and discount_campaign is not null));

drop table clinic_reception.offer_saved_defs;
notify pgrst, 'reload schema';
commit;
