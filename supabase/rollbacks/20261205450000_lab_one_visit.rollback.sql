-- Rollback of 20261205450000_lab_one_visit.sql. Orders already added on visits stay (they are normal orders); only the waiting
-- lines, the trigger, the RPC and the switch go.
begin;
drop trigger if exists trg_visit_opened_extras on clinic_reception.visits;
drop function if exists public.clinic_reception_appointment_extra_lines(uuid, text, jsonb);
drop function if exists clinic_reception.visit_opened_extras();
drop function if exists clinic_reception.appointment_extra_lines_apply(uuid, uuid);
drop function if exists clinic_reception.lab_merge_later_on();
drop table if exists clinic_reception.appointment_extra_lines;
commit;
