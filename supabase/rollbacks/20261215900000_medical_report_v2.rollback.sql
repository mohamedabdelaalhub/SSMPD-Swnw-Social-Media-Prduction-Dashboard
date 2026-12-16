-- Rollback of 20261215900000_medical_report_v2.sql («التقرير الطبي» v2: English text, the center's doctor, reception writes + one approval).
-- DROPS the new columns: the English text / English doctor name and specialty, the doctor key, the status and who approved and when
-- (export them first if needed). A report still «مستني اعتماد» becomes an ordinary report again (the old screens have no approval).
-- The RLS policies go back to the original ones in supabase/setup.sql (full archive / super admin / general manager write).
begin;
drop trigger if exists medical_report_guard on public.patient_medical_reports;
drop function if exists public.medical_report_guard();
drop function if exists public.medical_report_approve(uuid);
drop function if exists public.medical_report_context();

drop policy if exists "medical reports read" on public.patient_medical_reports;
create policy "medical reports read" on public.patient_medical_reports
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
  );
drop policy if exists "medical reports write" on public.patient_medical_reports;
create policy "medical reports write" on public.patient_medical_reports
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "medical reports update" on public.patient_medical_reports;
create policy "medical reports update" on public.patient_medical_reports
  for update using (public.has_archive_access() or public.can_manage_all_content());

drop function if exists public.medical_report_can_write();
drop function if exists public.medical_report_can_approve(text);
drop function if exists public.medical_report_is_my_doctor(text);

drop index if exists public.patient_medical_reports_pending_idx;
alter table public.patient_medical_reports drop column if exists approved_at;
alter table public.patient_medical_reports drop column if exists approved_by;
alter table public.patient_medical_reports drop column if exists status;
alter table public.patient_medical_reports drop column if exists doctor_key;
alter table public.patient_medical_reports drop column if exists specialty_en;
alter table public.patient_medical_reports drop column if exists doctor_name_en;
alter table public.patient_medical_reports drop column if exists body_text_en;
alter table public.patient_medical_reports drop column if exists language;
commit;
