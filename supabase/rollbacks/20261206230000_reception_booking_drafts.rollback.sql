-- Rollback of 20261206230000_reception_booking_drafts.sql (booking drafts «استكمل لاحقاً» / «حجوزات مش مكتملة»).
begin;
drop function if exists public.clinic_reception_booking_draft(uuid, text, jsonb);
drop table if exists clinic_reception.booking_drafts;
commit;
