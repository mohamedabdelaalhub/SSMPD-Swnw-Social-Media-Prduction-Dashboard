-- Rollback of 20261204200000_booking_requested_discount.sql (the «طالب فيزيتا شامل» flags are dropped with the columns;
-- booking discounts reception already saved on appointments stay as they are).
begin;
drop function if exists clinic_reception.fallback_api(text, jsonb);
alter function clinic_reception.fallback_api_before_vezeeta_request(text, jsonb) rename to fallback_api;
drop function if exists clinic_reception.fallback_row(clinic_reception.fallback_bookings);
alter function clinic_reception.fallback_row_before_vezeeta_request(clinic_reception.fallback_bookings) rename to fallback_row;
alter table clinic_reception.fallback_bookings drop column if exists requested_discount;
alter table public.customer_bookings drop column if exists requested_discount;
notify pgrst, 'reload schema';
commit;
