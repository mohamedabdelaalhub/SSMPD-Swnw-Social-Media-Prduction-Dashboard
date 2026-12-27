-- Rollback of 20261221310000_doctor_day_icd_rx.sql
-- Restores public.doctor_day to the body saved before the ICD change and drops the two prescription policies.
-- The ICD columns on clinic_reception.doctor_visit_notes(+_log) are KEPT (data is never dropped; the old body ignores them).
begin;
set local lock_timeout = '5s';
do $$
declare d text;
begin
  select def into d from clinic_reception.doctor_day_saved_defs where sig = 'icd-prior:public.doctor_day(text,jsonb)';
  if d is null then raise exception 'saved doctor_day body not found — nothing to roll back'; end if;
  execute d;
  delete from clinic_reception.doctor_day_saved_defs where sig = 'icd-prior:public.doctor_day(text,jsonb)';
end $$;
revoke all on function public.doctor_day(text, jsonb) from public, anon;
grant execute on function public.doctor_day(text, jsonb) to authenticated;
drop policy if exists "doctor day insert" on public.patient_prescriptions;
drop policy if exists "doctor day read" on public.patient_prescriptions;
commit;
