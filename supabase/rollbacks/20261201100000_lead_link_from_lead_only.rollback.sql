-- Rollback of 20261201100000_lead_link_from_lead_only: re-attaches the reception-side automatic link (same deferred constraint
-- trigger as 20261129170000) and removes the «لم يرد» lead attempt trigger. Attempts already written are kept.
begin;
drop trigger if exists reception_lead_booking_no_answer on clinic_reception.appointments;
drop function if exists clinic_reception.lead_booking_no_answer();
drop trigger if exists reception_auto_link_lead on clinic_reception.appointments;
create constraint trigger reception_auto_link_lead after insert on clinic_reception.appointments
  deferrable initially deferred for each row execute function clinic_reception.auto_link_lead_booking();
commit;
