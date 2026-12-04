-- Rollback of 20261205290000_patient_reception_visits.sql (read-only functions; no data was changed).
begin;
drop function if exists public.patient_reception_visits(uuid);
drop function if exists clinic_reception.lead_sourced(uuid);
drop function if exists clinic_reception.lead_cs_contact_before(uuid, timestamptz);
notify pgrst, 'reload schema';
commit;
