-- Rollback of 20261129170000_lead_auto_booking_link: removes the two appointment triggers and the read RPC.
-- Attributions / lead attempts / lead statuses already written by the automatic link are KEPT (they are history, and
-- sync_lead_booking / reports read them as any other lead booking). Nothing else changes.
begin;
drop trigger if exists reception_auto_link_lead on clinic_reception.appointments;
drop trigger if exists reception_lead_booking_follow on clinic_reception.appointments;
drop function if exists clinic_reception.auto_link_lead_booking();
drop function if exists clinic_reception.lead_booking_status_follow();
drop function if exists public.lead_latest_booking(uuid);
commit;
