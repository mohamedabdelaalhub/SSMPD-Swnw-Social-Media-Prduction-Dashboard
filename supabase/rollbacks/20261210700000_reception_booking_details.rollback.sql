-- Rollback of 20261210700000_reception_booking_details.sql: drops the one read-only function it added. Nothing else changed.
begin;
drop function if exists public.clinic_reception_booking_details(uuid, uuid);
commit;
