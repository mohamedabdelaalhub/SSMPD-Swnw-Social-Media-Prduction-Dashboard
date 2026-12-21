-- Exact rollback of 20261221300000_doctor_day_actions: the journey role rules go back to the saved body (a doctor can no longer «call»),
-- the four lab / radiology policies, public.doctor_day and its helpers are dropped.
-- The doctor's notes are clinical records: clinic_reception.doctor_visit_notes (+ _log) are KEPT (renamed with the suffix
-- _rolled_back_20261221) — never dropped by a rollback. Drop them by hand only after the owner says so.
begin;
set local lock_timeout = '5s';
do $$
declare r record; n int := 0;
begin
  if to_regclass('clinic_reception.doctor_day_saved_defs') is null then raise exception 'الملف ده مش متطبّق (doctor_day_saved_defs مش موجود)'; end if;
  for r in select sig, def from clinic_reception.doctor_day_saved_defs loop execute r.def; n := n + 1; end loop;
  if n <> 1 then raise exception 'متوقع دالة واحدة محفوظة، لقيت %', n; end if;
end $$;
drop policy if exists "doctor day insert" on public.patient_lab_requests;
drop policy if exists "doctor day read" on public.patient_lab_requests;
drop policy if exists "doctor day insert" on public.patient_radiology_requests;
drop policy if exists "doctor day read" on public.patient_radiology_requests;
drop function public.doctor_day(text, jsonb);
drop function public.doctor_day_case_patient(uuid);
drop function clinic_reception.doctor_day_own(uuid);
alter table clinic_reception.doctor_visit_notes rename to doctor_visit_notes_rolled_back_20261221;
alter table clinic_reception.doctor_visit_notes_log rename to doctor_visit_notes_log_rolled_back_20261221;
alter index clinic_reception.doctor_visit_notes_pkey rename to doctor_visit_notes_rb20261221_pkey;
alter index clinic_reception.doctor_visit_notes_patient_idx rename to doctor_visit_notes_rb20261221_patient_idx;
alter index clinic_reception.doctor_visit_notes_log_pkey rename to doctor_visit_notes_log_rb20261221_pkey;
alter index clinic_reception.doctor_visit_notes_log_appt_idx rename to doctor_visit_notes_log_rb20261221_appt_idx;
drop table clinic_reception.doctor_day_saved_defs;
notify pgrst, 'reload schema';
commit;
