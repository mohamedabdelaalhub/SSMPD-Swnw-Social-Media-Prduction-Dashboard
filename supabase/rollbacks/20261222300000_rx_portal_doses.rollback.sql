-- Rollback of 20261222300000_rx_portal_doses.sql
-- Restores set_patient_visit_medications to the body saved before the change, drops the triggers and functions.
-- KEPT on purpose (data is never dropped): lines / rx_free_text, dose_from / dose_until, patient_rx_items, patient_rx_dose_records, the portal visibility rows,
-- the corrected scheduled_key check, and the guard that refuses deleting a prescription / visit medicine that has dose records — WITHOUT it the restored
-- set_patient_visit_medications would delete them again; with it that function refuses such an edit instead.
-- Redeploy the previous patient-portal-medications function together with this rollback (the new one calls the dropped functions).
begin;
set local lock_timeout = '5s';
do $$
declare d text;
begin
  select def into d from clinic_reception.doctor_day_saved_defs where sig = 'rx-prior:public.set_patient_visit_medications(uuid,jsonb)';
  if d is null then raise exception 'saved set_patient_visit_medications body not found — nothing to roll back'; end if;
  execute d;
  delete from clinic_reception.doctor_day_saved_defs where sig = 'rx-prior:public.set_patient_visit_medications(uuid,jsonb)';
end $$;
drop trigger if exists rx_lines_before on public.patient_prescriptions;
drop trigger if exists rx_lines_after on public.patient_prescriptions;
drop function if exists public.patient_portal_rx_record(uuid, text, uuid, text, text);
drop function if exists public.patient_portal_rx_plan(uuid);
drop function if exists public.patient_portal_rx_patients(uuid);
drop function if exists public.visit_medication_doses(uuid);
drop function if exists public.rx_item_doses(uuid);
drop function if exists public.visit_medication_has_records(uuid);
drop function if exists public.rx_lines_after();
drop function if exists public.rx_lines_before();
drop function if exists public.rx_line_text(jsonb);
drop function if exists public.rx_line_tracked(jsonb);
drop function if exists public.rx_line_clean(jsonb);
drop function if exists public.rx_freq_word(text);
drop function if exists public.rx_day_word(integer);
drop function if exists public.rx_now();
commit;
