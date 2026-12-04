-- Rollback of 20261204120000_icd11_diagnosis_code.sql: drops the ICD-11 code columns (the diagnosis text stays untouched).
-- Deploy the previous render-patients.js first, or saves from the new screens will fail on the missing columns.
begin;
do $$
declare t text;
begin
  foreach t in array array['patient_prescriptions', 'patient_lab_requests', 'patient_radiology_requests'] loop
    execute format('alter table public.%I drop constraint if exists %I', t, t || '_icd_code_format');
    execute format('alter table public.%I drop column if exists diagnosis_icd_release', t);
    execute format('alter table public.%I drop column if exists diagnosis_icd_code', t);
  end loop;
end $$;
commit;
