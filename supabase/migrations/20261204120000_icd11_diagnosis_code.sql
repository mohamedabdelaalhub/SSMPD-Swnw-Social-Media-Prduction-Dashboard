-- ICD-11 code on the diagnosis field (owner 2026-12-04: «لما الطبيب يكتب جزء من التشخيص يكمله والدكتور يقول تمام ولا يعدل فيه»).
-- The doctor picks a WHO ICD-11 MMS suggestion in «روشتة» / «طلب تحاليل» / «طلب أشعة»; the free-text `diagnosis` stays the
-- printed text (editable, always allowed), and the picked code is stored beside it with the WHO release it came from.
-- The code list itself is NOT in the database: it is a static file (assets/data/icd11-mms-2026-01.json, CC BY-ND 3.0 IGO) and
-- the search runs in the browser, so nothing a doctor types leaves the device.
-- Additive only: two nullable columns per table, format check, a code never stored without a release. RLS unchanged
-- (the existing row policies cover the new columns). Rollback: supabase/rollbacks/20261204120000_icd11_diagnosis_code.rollback.sql
begin;
do $$
declare t text;
begin
  foreach t in array array['patient_prescriptions', 'patient_lab_requests', 'patient_radiology_requests'] loop
    execute format('alter table public.%I add column if not exists diagnosis_icd_code text', t);
    execute format('alter table public.%I add column if not exists diagnosis_icd_release text', t);
    execute format('alter table public.%I drop constraint if exists %I', t, t || '_icd_code_format');
    execute format($c$alter table public.%I add constraint %I check (
        diagnosis_icd_code is null
        or (diagnosis_icd_code ~ '^[0-9A-Z]{4}(\.[0-9A-Z]{1,2})?$' and diagnosis_icd_release is not null
            and diagnosis_icd_release ~ '^[0-9]{4}-[0-9]{2}$'))$c$,
      t, t || '_icd_code_format');
    execute format('comment on column public.%I.diagnosis_icd_code is %L', t,
      'WHO ICD-11 MMS code picked for the diagnosis (null = free text only). The printed text stays in diagnosis.');
    execute format('comment on column public.%I.diagnosis_icd_release is %L', t,
      'ICD-11 MMS release of diagnosis_icd_code, e.g. 2026-01 (yearly WHO update; old rows keep their release).');
  end loop;
end $$;
commit;
