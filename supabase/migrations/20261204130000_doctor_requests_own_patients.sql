-- A referred doctor writes prescriptions, lab requests and radiology requests for HIS OWN patients only
-- (owner 2026-12-04: «عايز الدكتور يكتب لمرضاه هو بس» — not the whole archive, so no has_archive_access for doctors).
-- "His patients" = public.is_assigned_doctor_for_patient(patient_id): a pending referral (patient_doctor_assignments) to
-- this admin (my_admin_id(), active only). Reading those rows was already allowed (the *read policies include it).
-- Additive PERMISSIVE policies only: the existing has_archive_access / can_manage_all_content policies are not touched.
-- No delete policy for doctors, no document upload, no archive-wide read (patients / patient_files RLS unchanged).
-- The prescription pair may already exist live under the older names "prescriptions write/update" (setup.sql section of
-- the doctor-visits change); the new names below are separate and only OR in the same condition, so applying is safe.
-- Rollback: supabase/rollbacks/20261204130000_doctor_requests_own_patients.rollback.sql
begin;
do $$
declare t text;
begin
  foreach t in array array['patient_prescriptions', 'patient_lab_requests', 'patient_radiology_requests'] loop
    execute format('drop policy if exists %I on public.%I', 'assigned doctor insert', t);
    execute format('create policy %I on public.%I for insert to authenticated with check (public.is_assigned_doctor_for_patient(patient_id))',
      'assigned doctor insert', t);
    execute format('drop policy if exists %I on public.%I', 'assigned doctor update', t);
    execute format('create policy %I on public.%I for update to authenticated using (public.is_assigned_doctor_for_patient(patient_id)) with check (public.is_assigned_doctor_for_patient(patient_id))',
      'assigned doctor update', t);
  end loop;
end $$;
commit;
