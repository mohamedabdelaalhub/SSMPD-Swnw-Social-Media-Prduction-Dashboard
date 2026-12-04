-- Live dry-run for migration 20261204235000_doctor_requests_own_patients («الدكتور يكتب لمرضاه هو بس»). Everything rolls back.
-- 1) The migration statements, verbatim. 2) Fixtures as postgres: a REAL live referred doctor (active admin with
-- has_archive_view_only, no has_archive_access), a pending referral of patient A to him, and patient B without one.
-- 3) As that doctor through RLS (`authenticated`): INSERT + UPDATE on the 3 tables for A work; INSERT for B is refused;
-- DELETE does nothing; B's patient row, files and requests stay invisible. Fixture reads as postgres (reset role).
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

-- fixtures (as postgres)
reset role;
do $$
declare v_uid uuid; v_doc uuid; v_a uuid; v_b uuid;
begin
  select user_id, id into v_uid, v_doc from public.admins
   where active and user_id is not null and has_archive_view_only and not coalesce(has_archive_access, false) and role <> 'super_admin'
   order by (role = 'sono_doctor') desc, created_at limit 1;
  if v_uid is null then raise exception 'need an active referred doctor (has_archive_view_only, no archive access)'; end if;
  select id into v_a from public.patients p
   where not exists (select 1 from public.patient_doctor_assignments d where d.patient_id = p.id and d.doctor_id = v_doc) order by created_at limit 1;
  select id into v_b from public.patients p
   where p.id <> v_a and not exists (select 1 from public.patient_doctor_assignments d where d.patient_id = p.id and d.doctor_id = v_doc and d.status = 'pending')
   order by created_at desc limit 1;
  if v_a is null or v_b is null then raise exception 'need two patients'; end if;
  insert into public.patient_doctor_assignments (patient_id, doctor_id, assigned_by, status) values (v_a, v_doc, v_doc, 'pending');
  raise notice 'doctor dry-run as admin %', v_doc;
  perform set_config('dr.admin', v_doc::text, true);
  perform set_config('dr.a', v_a::text, true);
  perform set_config('dr.b', v_b::text, true);
  perform set_config('dr.b_files', (select count(*) from public.patient_files where patient_id = v_b)::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', v_uid::text, true);
end $$;

-- the doctor, through RLS
set local role authenticated;
do $$
declare v_a uuid := current_setting('dr.a')::uuid; v_b uuid := current_setting('dr.b')::uuid; v_by uuid := current_setting('dr.admin')::uuid;
  v_id uuid; t text; n int; ok boolean;
begin
  if public.has_archive_access() then raise exception 'the dry-run doctor must not have archive access'; end if;
  if not public.is_assigned_doctor_for_patient(v_a) then raise exception 'fixture referral not seen'; end if;
  if public.is_assigned_doctor_for_patient(v_b) then raise exception 'patient B must not be assigned'; end if;

  insert into public.patient_prescriptions (patient_id, doctor_name, diagnosis, rx_text, created_by) values (v_a, 'dry-run', 'dry-run', 'dry-run', v_by) returning id into v_id;
  update public.patient_prescriptions set diagnosis = 'dry-run edited', updated_at = now() where id = v_id;
  if not found then raise exception 'prescription update refused'; end if;
  insert into public.patient_lab_requests (patient_id, doctor_name, diagnosis, tests, created_by) values (v_a, 'dry-run', 'dry-run', '["CBC"]'::jsonb, v_by) returning id into v_id;
  update public.patient_lab_requests set diagnosis = 'dry-run edited', updated_at = now() where id = v_id;
  if not found then raise exception 'lab update refused'; end if;
  insert into public.patient_radiology_requests (patient_id, doctor_name, diagnosis, items, created_by) values (v_a, 'dry-run', 'dry-run', '[]'::jsonb, v_by) returning id into v_id;
  update public.patient_radiology_requests set diagnosis = 'dry-run edited', updated_at = now() where id = v_id;
  if not found then raise exception 'radiology update refused'; end if;

  foreach t in array array['patient_prescriptions', 'patient_lab_requests', 'patient_radiology_requests'] loop
    ok := false;
    begin
      execute format('insert into public.%I (patient_id, diagnosis) values ($1, %L)', t, 'dry-run') using v_b;
    exception when insufficient_privilege then ok := true;
    end;
    if not ok then raise exception '% accepted a row for a patient not referred to the doctor', t; end if;
    execute format('delete from public.%I where patient_id = $1', t) using v_a;
    get diagnostics n = row_count;
    if n <> 0 then raise exception '% let the doctor delete', t; end if;
    execute format('select count(*) from public.%I where patient_id = $1', t) into n using v_b;
    if n <> 0 then raise exception '% shows another patient''s rows to the doctor', t; end if;
  end loop;
  if exists (select 1 from public.patients where id = v_b) then raise exception 'doctor reads a patient not referred to him'; end if;
  if (select count(*) from public.patient_files where patient_id = v_b) <> 0 then raise exception 'doctor reads another patient''s files'; end if;
  raise notice 'doctor own-patients dry-run OK: writes for the referred patient, refused for another, no delete, no foreign reads (B had % files)', current_setting('dr.b_files');
end $$;

reset role;
rollback;
