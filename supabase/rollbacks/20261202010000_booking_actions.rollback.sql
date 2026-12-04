-- Rollback of 20261202010000_booking_actions.sql. Approval numbers already typed stay on the bookings (data), with their events.
begin;
set local lock_timeout = '5s';
drop function if exists public.clinic_reception_booking_actions(uuid, text, jsonb);
commit;
