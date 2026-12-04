-- Rollback of 20261204235000_doctor_requests_own_patients.sql: drops only the two additive doctor policies per table.
begin;
do $$
declare t text;
begin
  foreach t in array array['patient_prescriptions', 'patient_lab_requests', 'patient_radiology_requests'] loop
    execute format('drop policy if exists %I on public.%I', 'assigned doctor insert', t);
    execute format('drop policy if exists %I on public.%I', 'assigned doctor update', t);
  end loop;
end $$;
commit;
