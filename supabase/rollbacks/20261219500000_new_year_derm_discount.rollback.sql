-- Rollback of 20261219500000_new_year_derm_discount.sql («خصم رأس السنة» للجلدية والتجميل). Restores the previous wrappers,
-- booking_discount_apply (body of 20261122110000), booking_discount_exclusive (body of 20261126170000), the discount checks
-- (20261203100000 / 20261126170000), the snapshot and invoice-print wrappers (with the grants they have now) and drops the campaign
-- table, the report and the helpers. Discounts already APPLIED stay on their orders (orders.discount + approved requests keep their
-- percent); open bookings that carry a 'new_year' discount become «خصم خاص» with the same label as the reason, so nothing breaks.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.set_booking_discount_before_new_year(uuid,uuid,jsonb,uuid)') is null then raise exception 'not applied'; end if;
end $$;
drop function public.clinic_reception_report_campaign_discounts(text);
do $$
declare g text[];
begin
  g := array(select x from unnest(array['authenticated', 'service_role']) x
              where case when exists (select 1 from pg_roles where rolname = x) then has_function_privilege(x, 'public.clinic_reception_snapshot(uuid,date,date)', 'execute') else false end);
  drop function public.clinic_reception_snapshot(uuid, date, date);
  alter function clinic_reception.snapshot_before_new_year(uuid, date, date) set schema public;
  alter function public.snapshot_before_new_year(uuid, date, date) rename to clinic_reception_snapshot;
  revoke all on function public.clinic_reception_snapshot(uuid, date, date) from public, anon;
  if cardinality(g) > 0 then execute format('grant execute on function public.clinic_reception_snapshot(uuid, date, date) to %s', array_to_string(g, ', ')); end if;
  g := array(select x from unnest(array['authenticated', 'service_role']) x
              where case when exists (select 1 from pg_roles where rolname = x) then has_function_privilege(x, 'public.clinic_reception_invoice_print(uuid,uuid)', 'execute') else false end);
  drop function public.clinic_reception_invoice_print(uuid, uuid);
  alter function clinic_reception.invoice_print_before_new_year(uuid, uuid) set schema public;
  alter function public.invoice_print_before_new_year(uuid, uuid) rename to clinic_reception_invoice_print;
  revoke all on function public.clinic_reception_invoice_print(uuid, uuid) from public, anon;
  if cardinality(g) > 0 then execute format('grant execute on function public.clinic_reception_invoice_print(uuid, uuid) to %s', array_to_string(g, ', ')); end if;
end $$;
drop function clinic_reception.desk_campaigns_for(uuid, date);
drop trigger new_year_order_discount on clinic_reception.orders;
drop function clinic_reception.new_year_order_discount();
drop trigger new_year_copy_skip on clinic_reception.discount_requests;
drop function clinic_reception.new_year_copy_skip();
drop function clinic_reception.order_discount(uuid, uuid, jsonb, uuid);
alter function clinic_reception.order_discount_before_new_year(uuid, uuid, jsonb, uuid) rename to order_discount;
drop function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid);
alter function clinic_reception.set_booking_discount_before_new_year(uuid, uuid, jsonb, uuid) rename to set_booking_discount;
create or replace function clinic_reception.booking_discount_apply() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap record; why text; ok boolean; pct numeric; used int;
begin
  if new.entitlement_id is not null then return new; end if;
  select a.* into ap from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = new.visit_id;
  if not found or ap.discount_kind is null or ap.service_id is distinct from new.service_id then return new; end if;
  if (select count(*) from clinic_reception.orders o where o.visit_id = new.visit_id and o.service_id = new.service_id) > 1 then return new; end if;
  if ap.discount_kind in ('syndicate', 'vezeeta') and ap.discount_card_expiry < (now() at time zone 'Africa/Cairo')::date then
    raise exception 'كارت الخصم (%) منتهي — شيل الخصم من الحجز أو حدّثه قبل تسجيل الحضور',
      case when ap.discount_kind = 'vezeeta' then 'فيزيتا شامل' else ap.discount_org_name end;
  end if;
  pct := ap.discount_percent;
  if ap.discount_kind = 'family' then
    used := clinic_reception.family_visits(ap.patient_id, ap.id);
    pct := clinic_reception.family_percent(used);
    update clinic_reception.appointments set discount_percent = pct where id = ap.id;
  end if;
  why := 'خصم الحجز: ' || case ap.discount_kind
           when 'syndicate' then case ap.discount_org_type when 'syndicate' then 'نقابة' when 'club' then 'نادي' else 'جهة' end
                || ' — ' || ap.discount_org_name || ' — كارنيه ' || ap.discount_card_no
           when 'vezeeta' then 'فيزيتا شامل — كارت ' || ap.discount_card_no
           when 'family' then 'كارت العيلة — زيارة العيلة رقم ' || (used + 1)
           else 'خصم خاص — ' || ap.discount_reason end;
  ok := pct <= clinic_reception.booking_discount_max_for(ap.discount_kind);
  insert into clinic_reception.discount_requests(workspace_id, order_id, percent, reason, created_by, status)
    values (new.workspace_id, new.id, pct, why, coalesce(ap.discount_by, ap.created_by), case when ok then 'approved' else 'pending' end);
  if ok then update clinic_reception.orders set discount = pct where id = new.id; end if;
  return new;
end $$;
revoke all on function clinic_reception.booking_discount_apply() from public, anon, authenticated;
create or replace function clinic_reception.booking_discount_exclusive() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare oid uuid := new.order_id; ap record;
begin
  select a.discount_kind, a.discount_org_name into ap
    from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
   where o.id = oid;
  if not found or ap.discount_kind is null then return new; end if;
  if tg_table_name = 'discount_requests' and new.reason like 'خصم الحجز: %' then return new; end if;
  raise exception 'الحجز ده عليه خصم % — مينفعش خصم تاني ولا سعر تعاقد عليه',
    case ap.discount_kind when 'syndicate' then 'نقابة / نادي (' || ap.discount_org_name || ')' when 'vezeeta' then 'فيزيتا شامل'
      when 'family' then 'كارت العيلة' when 'staff' then 'العاملين بالمركز' else 'خاص' end;
end $$;
revoke all on function clinic_reception.booking_discount_exclusive() from public, anon, authenticated;
drop trigger new_year_appointment_guard on clinic_reception.appointments;
drop function clinic_reception.new_year_appointment_guard();
drop function clinic_reception.new_year_audit(uuid, uuid, uuid, jsonb);
drop function clinic_reception.new_year_exceptional_on(uuid);
drop function clinic_reception.new_year_percent_ok(jsonb, numeric);
drop function clinic_reception.desk_campaign_swap_offer(uuid, text);
drop function clinic_reception.desk_campaign_base_price(uuid, date);
drop function clinic_reception.booking_discount_max_for(text, uuid, date, uuid);
drop function clinic_reception.desk_campaign_check(text, uuid, uuid, date);
drop function clinic_reception.desk_campaign_service_out(text, uuid);
drop function clinic_reception.desk_campaign_branch_ok(uuid, uuid);
update clinic_reception.appointments set discount_kind = 'special', discount_reason = coalesce(discount_label, discount_reason, 'خصم رأس السنة')
 where discount_kind = 'new_year';
alter table clinic_reception.appointments drop constraint appointments_discount_kind_check;
alter table clinic_reception.appointments add constraint appointments_discount_kind_check
  check (discount_kind in ('syndicate', 'special', 'vezeeta', 'family', 'staff'));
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
alter table clinic_reception.appointments drop column discount_campaign, drop column discount_label;
alter table clinic_reception.orders drop column discount_label, drop column discount_campaign;
drop table clinic_reception.desk_discount_campaigns;
notify pgrst, 'reload schema';
commit;
