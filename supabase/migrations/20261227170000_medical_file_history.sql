-- «سجل التعديلات» of the medical file (owner 2026-12-27, readiness plan: a history of every change). A draft until the owner's separate word.
-- 1) public.medical_history: who, when, the old value, the new value and, for a record taken out of the file, the reason. ONE trigger function on every medical table. Closed to every client role.
--      added   : one short line (who, when); the record itself holds the content.
--      changed : only the fields that changed, old and new. A save that changes nothing writes nothing.
--      removed : the whole old record, so nothing is lost any more.
--    A value above 100 KB is not copied: its size and md5 are kept instead. Uploaded files are not copied (their details are).
-- 2) public.medical_record_void(table, id, reason): what the delete buttons call now. The record leaves the file (every screen, the portal and the reports stop showing it, exactly as a delete does today)
--      and stays in the history with the reason. It runs as the caller, so who may do it is exactly today's delete rules; no policy or grant of a medical table changes.
--      A delete that comes from an older screen without a reason is not refused; it is kept in full and shown as «من غير سبب».
-- 3) public.medical_file_history(patient, before): the only way to read it. For accounts that may read the file. The psychology, speech-therapy and behaviour parts
--    follow the file of 20261227160000: never for reception, customer service and nursing accounts, also with an archive flag (managers and head nursing keep them); a referred doctor sees none of the three;
--    a treating doctor sees speech, and psychology / behaviour only in the psychology department. The rule for the three is proposed, agreed by the medical reviewer 2026-12-27, not yet by the owner.
-- Not repeated here because they already keep their own history: the doctor's visit notes, the pre-examination, clinical drafts, specialists' records (append only), dose and meal ticks.
-- Works with or without 20261227100000 (smoking) and 20261227160000 (who reads the file), in any order.
-- Rollback: supabase/rollbacks/20261227170000_medical_file_history.rollback.sql (keeps a history that has rows) · PGlite: tests/medical-file-history-sql.cjs · Live dry-run: tests/medical-file-history-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.medical_record_void(text,uuid,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.my_admin_id()') is null or to_regprocedure('public.patient_in_scope(uuid)') is null or to_regprocedure('public.is_assigned_doctor_for_patient(uuid)') is null
     or to_regclass('public.patient_allergy_records') is null or to_regclass('public.patient_psychology_sessions') is null or to_regclass('public.patient_visit_medications') is null then raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

create table if not exists public.medical_history(
  id bigint generated always as identity primary key,
  at timestamptz not null default clock_timestamp(),
  actor uuid,                                   -- the staff account; null = the system, the portal or a maintenance script
  tbl text not null, row_id uuid not null,
  patient_id uuid,                              -- no foreign key on purpose: the history outlives the file
  op text not null check (op in ('add', 'change', 'remove')),
  before jsonb, after jsonb,
  reason text);
create index if not exists medical_history_patient on public.medical_history(patient_id, id desc);
create index if not exists medical_history_removed on public.medical_history(row_id) where op = 'remove';
alter table public.medical_history enable row level security;
revoke all on public.medical_history from public, anon, authenticated, service_role;

create function public.medical_history_value(v jsonb) returns jsonb language sql immutable set search_path = pg_catalog as $$
  select case when octet_length(v::text) > 100000 then jsonb_build_object('too_big', octet_length(v::text), 'md5', md5(v::text)) else v end $$;
revoke all on function public.medical_history_value(jsonb) from public, anon, authenticated;

create function public.medical_history_write() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o jsonb; n jsonb; r jsonb; b jsonb; a jsonb; pid uuid; rid uuid; why text;
  -- bookkeeping of the row itself, and the follow-up status, which already keeps its own who and when
  quiet constant text[] := array['updated_at', 'updated_by', 'follow_up_status', 'follow_up_status_at', 'follow_up_status_by'];
begin
  if tg_op = 'UPDATE' then
    o := to_jsonb(old); n := to_jsonb(new);
    select jsonb_object_agg(e.key, public.medical_history_value(o->e.key)), jsonb_object_agg(e.key, public.medical_history_value(e.value)) into b, a
      from jsonb_each(n) e where e.value is distinct from o->e.key and not e.key = any(quiet);
    if a is null then return null; end if;
    r := n;
  elsif tg_op = 'DELETE' then
    r := to_jsonb(old); why := nullif(btrim(coalesce(current_setting('swnw.void_reason', true), '')), '');
    select jsonb_object_agg(e.key, public.medical_history_value(e.value)) into b from jsonb_each(r) e where e.value <> 'null'::jsonb;
  else r := to_jsonb(new);
  end if;
  rid := coalesce(r->>'id', r->>'patient_id')::uuid;
  pid := case when tg_table_name = 'patients' then rid else (r->>'patient_id')::uuid end;
  if pid is null and r ? 'visit_id' then   -- a medicine of a visit; when the visit itself is being removed, its own line is already here
    select v.patient_id into pid from public.patient_visits v where v.id = (r->>'visit_id')::uuid;
    if pid is null then select h.patient_id into pid from public.medical_history h where h.row_id = (r->>'visit_id')::uuid and h.op = 'remove' order by h.id desc limit 1; end if;
  end if;
  insert into public.medical_history(actor, tbl, row_id, patient_id, op, before, after, reason)
    values (public.my_admin_id(), tg_table_name, rid, pid, case tg_op when 'INSERT' then 'add' when 'UPDATE' then 'change' else 'remove' end, b, a, why);
  return case when tg_op = 'DELETE' then old end;
end $$;
revoke all on function public.medical_history_write() from public, anon, authenticated;

do $$ declare t text; begin
  foreach t in array array['patient_medical_profile', 'patient_visits', 'patient_visit_medications', 'patient_medical_reports', 'patient_echo_reports', 'patient_dental_reports', 'patient_physio_reports',
      'patient_prescriptions', 'patient_lab_requests', 'patient_radiology_requests', 'patient_nutrition_visits', 'patient_speech_profiles', 'patient_speech_sessions', 'patient_psychology_profiles',
      'patient_psychology_sessions', 'patient_development_assessments', 'patient_files', 'patient_allergy_records'] loop
    execute format('create trigger zz_medical_history after insert or update on public.%I for each row execute function public.medical_history_write()', t);
    execute format('create trigger zz_medical_history_removed before delete on public.%I for each row execute function public.medical_history_write()', t);
  end loop;
end $$;
-- the patient's own row: only its removal, which takes the whole file with it
create trigger zz_medical_history_removed before delete on public.patients for each row execute function public.medical_history_write();

-- ---------------------------------------------------------------- void with a reason: the caller's own delete rights, nothing more
create function public.medical_record_void(p_table text, p_id uuid, p_reason text) returns jsonb
language plpgsql security invoker set search_path = pg_catalog, public as $$
declare n bigint; why text := btrim(regexp_replace(coalesce(p_reason, ''), '[[:space:]]+', ' ', 'g'));
begin
  if auth.uid() is null then raise exception 'سجّل الدخول أولًا' using errcode = '42501'; end if;
  if p_table is null or not p_table = any(array['patients', 'patient_visits', 'patient_medical_reports', 'patient_echo_reports', 'patient_dental_reports', 'patient_physio_reports', 'patient_prescriptions',
      'patient_lab_requests', 'patient_radiology_requests', 'patient_nutrition_visits', 'patient_speech_sessions', 'patient_psychology_sessions', 'patient_files']) then raise exception 'السجل ده ما بيتلغيش من هنا'; end if;
  if length(why) < 3 or length(why) > 500 then raise exception 'اكتب سبب الإلغاء (من 3 إلى 500 حرف)'; end if;
  perform set_config('swnw.void_reason', why, true);
  execute format('delete from public.%I where id = $1', p_table) using p_id;
  get diagnostics n = row_count;
  perform set_config('swnw.void_reason', '', true);
  if n = 0 then raise exception 'السجل ده اتلغى قبل كده، أو حسابك مالوش صلاحية يلغيه' using errcode = '42501'; end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.medical_record_void(text, uuid, text) from public, anon;
grant execute on function public.medical_record_void(text, uuid, text) to authenticated;   -- grant-decision: public.medical_record_void — runs as the caller, whose own delete policies decide

-- ---------------------------------------------------------------- the one checked reader
create function public.medical_file_history(p_patient uuid, p_before bigint default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare archive boolean; file_ok boolean; assigned boolean; treats boolean := false; treats_psy boolean := false; psy boolean; speech boolean; beh boolean; closed boolean; out_v jsonb;
begin
  if public.my_admin_id() is null or p_patient is null or not public.instinct_not_ai() or (public.patient_branch_ids() is not null and not public.patient_in_scope(p_patient)) then
    raise exception 'حسابك مالوش صلاحية يشوف سجل التعديلات' using errcode = '42501'; end if;
  archive := public.has_archive_access() or public.has_archive_review_access(); assigned := public.is_assigned_doctor_for_patient(p_patient);
  closed := (public.has_role('reception') or public.has_role('customer_service') or public.has_role('nursing')) and not public.can_manage_all_content() and not public.has_role('head_nursing');
  if to_regprocedure('public.my_treated_patients(boolean)') is not null then   -- 20261227160000: the treating doctor reads the file
    execute 'select $1 in (select public.my_treated_patients(false)), $1 in (select public.my_treated_patients(true))' into treats, treats_psy using p_patient; end if;
  file_ok := archive or assigned or treats or public.can_access_leads();
  if not coalesce(file_ok, false) then raise exception 'حسابك مالوش صلاحية يشوف سجل التعديلات' using errcode = '42501'; end if;
  speech := public.can_manage_all_content() or (archive and not closed) or treats;
  psy := public.can_manage_all_content() or (archive and not closed) or treats_psy;
  beh := (archive and not closed) or treats_psy;
  with h as (select x.* from public.medical_history x where x.patient_id = p_patient and (p_before is null or x.id < p_before)
      and case when x.tbl in ('patient_psychology_profiles', 'patient_psychology_sessions') then psy
               when x.tbl in ('patient_speech_profiles', 'patient_speech_sessions') then speech
               -- the kind never changes, so a change line does not carry it: from the form itself, or from the line of its removal; unknown = behaviour
               when x.tbl = 'patient_development_assessments' then beh or (archive and coalesce(x.before->>'assessment_kind', (select f.assessment_kind from public.patient_development_assessments f where f.id = x.row_id),
                 (select g.before->>'assessment_kind' from public.medical_history g where g.row_id = x.row_id and g.op = 'remove' order by g.id desc limit 1)) is not distinct from 'skills')
               when x.tbl = 'patient_files' then archive or assigned or (treats and coalesce(x.before->>'category', (select f.category from public.patient_files f where f.id = x.row_id), 'id_document') not in ('id_document', 'insurance')) else true end
    order by x.id desc limit 31),
  p as (select * from h order by id desc limit 30)
  select jsonb_build_object('psychology', coalesce(psy, false), 'speech', coalesce(speech, false), 'behavior', coalesce(beh, false), 'more', (select count(*) > 30 from h), 'rows', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'at', p.at, 'by', (select a.name from public.admins a where a.id = p.actor),
      'kind', p.tbl, 'op', p.op, 'reason', p.reason, 'before', p.before - hidden.k, 'after', p.after - hidden.k) order by p.id desc)
    from p, (select array['id', 'patient_id', 'visit_id', 'created_by', 'updated_by', 'created_at', 'updated_at', 'uploaded_by', 'reviewed_by', 'approved_by', 'author_id', 'drive_file_id', 'checksum', 'doctor_key', 'contract_id',
      'insurance_plan_id', 'template_id', 'national_id_hash', 'phone_normalized', 'is_encrypted', 'mime_type', 'diagnosis_icd_release', 'seen', 'branch_id'] k) hidden), '[]')) into out_v;
  return out_v;
end $$;
revoke all on function public.medical_file_history(uuid, bigint) from public, anon;
grant execute on function public.medical_file_history(uuid, bigint) to authenticated;   -- grant-decision: public.medical_file_history — every row passes the checks above

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
