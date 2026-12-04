-- Live dry-run for migration 20261204120000_icd11_diagnosis_code (ICD-11 code on the diagnosis field). Everything rolls back.
-- 1) The migration statements, verbatim. 2) As a REAL doctor (an active «طبيب سونو» with archive access — the users who write
-- prescriptions / lab / radiology requests; falls back to another active archive user, named in a NOTICE), through RLS as
-- `authenticated`: INSERT + UPDATE on the three tables with code 5A11 / release 2026-01 and again with null code (free text).
-- 3) As postgres: malformed codes / a code without release are refused by the CHECK. Fixture reads as postgres (reset role).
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

-- fixtures (as postgres)
reset role;
do $$
declare v_uid uuid; v_admin uuid; v_role text; v_patient uuid;
begin
  select user_id, id, role into v_uid, v_admin, v_role from public.admins
   where active and user_id is not null and has_archive_access and role = 'sono_doctor' order by created_at limit 1;
  if v_uid is null then
    select user_id, id, role into v_uid, v_admin, v_role from public.admins
     where active and user_id is not null and has_archive_access and role <> 'super_admin' order by created_at limit 1;
  end if;
  if v_uid is null then raise exception 'need an active admin with archive access'; end if;
  select id into v_patient from public.patients order by created_at limit 1;
  if v_patient is null then raise exception 'need a patient row'; end if;
  raise notice 'icd11 dry-run as admin % (role %)', v_admin, v_role;
  perform set_config('icd11.admin', v_admin::text, true);
  perform set_config('icd11.patient', v_patient::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', v_uid::text, true);
end $$;

-- the doctor, through RLS
set local role authenticated;
do $$
declare v_p uuid := current_setting('icd11.patient')::uuid; v_by uuid := current_setting('icd11.admin')::uuid; v_id uuid; v_code text; t text;
begin
  if not public.has_archive_access() then raise exception 'the dry-run user has no archive access'; end if;
  foreach v_code in array array['5A11', null] loop
    insert into public.patient_prescriptions (patient_id, doctor_name, diagnosis, rx_text, created_by, diagnosis_icd_code, diagnosis_icd_release)
      values (v_p, 'dry-run', 'سكري من النمط 2', 'dry-run', v_by, v_code, case when v_code is null then null else '2026-01' end) returning id into v_id;
    update public.patient_prescriptions set diagnosis = 'سكري — dry-run', diagnosis_icd_code = v_code,
      diagnosis_icd_release = case when v_code is null then null else '2026-01' end, updated_at = now() where id = v_id;
    if not found then raise exception 'prescription update matched nothing'; end if;
    if (select diagnosis_icd_code from public.patient_prescriptions where id = v_id) is distinct from v_code then raise exception 'prescription code not saved'; end if;

    insert into public.patient_lab_requests (patient_id, doctor_name, diagnosis, tests, created_by, diagnosis_icd_code, diagnosis_icd_release)
      values (v_p, 'dry-run', 'سكري', '["HbA1c"]'::jsonb, v_by, v_code, case when v_code is null then null else '2026-01' end) returning id into v_id;
    update public.patient_lab_requests set diagnosis = 'سكري — dry-run', diagnosis_icd_code = v_code,
      diagnosis_icd_release = case when v_code is null then null else '2026-01' end, updated_at = now() where id = v_id;
    if not found then raise exception 'lab update matched nothing'; end if;
    if (select diagnosis_icd_code from public.patient_lab_requests where id = v_id) is distinct from v_code then raise exception 'lab code not saved'; end if;

    insert into public.patient_radiology_requests (patient_id, doctor_name, diagnosis, items, created_by, diagnosis_icd_code, diagnosis_icd_release)
      values (v_p, 'dry-run', 'سكري', '[]'::jsonb, v_by, v_code, case when v_code is null then null else '2026-01' end) returning id into v_id;
    update public.patient_radiology_requests set diagnosis = 'سكري — dry-run', diagnosis_icd_code = v_code,
      diagnosis_icd_release = case when v_code is null then null else '2026-01' end, updated_at = now() where id = v_id;
    if not found then raise exception 'radiology update matched nothing'; end if;
    if (select diagnosis_icd_code from public.patient_radiology_requests where id = v_id) is distinct from v_code then raise exception 'radiology code not saved'; end if;
  end loop;
  raise notice 'icd11 doctor insert/update OK on the 3 tables (5A11/2026-01 and null)';
end $$;

-- the CHECK (as postgres)
reset role;
do $$
declare v_p uuid := current_setting('icd11.patient')::uuid; bad text[]; t text; ok boolean;
begin
  foreach t in array array['patient_prescriptions', 'patient_lab_requests', 'patient_radiology_requests'] loop
    foreach bad slice 1 in array array[array['5a11', '2026-01'], array['XYZ', '2026-01'], array['BA00.123', '2026-01'], array['BA00', null], array['BA00', '2026']] loop
      ok := false;
      begin
        execute format('insert into public.%I (patient_id, diagnosis, diagnosis_icd_code, diagnosis_icd_release) values ($1, %L, $2, $3)', t, 'dry-run')
          using v_p, bad[1], bad[2];
      exception when check_violation then ok := true;
      end;
      if not ok then raise exception '% accepted a bad code %', t, bad; end if;
    end loop;
  end loop;
  raise notice 'icd11 CHECK refuses bad codes on the 3 tables';
end $$;

rollback;
