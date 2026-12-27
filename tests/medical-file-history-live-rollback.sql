-- Live dry-run of 20261227170000_medical_file_history.sql. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept.
-- Invented accounts, one invented patient and invented rows only; nothing of a real person is read out (the I rows are counts and sizes).
-- Works before or after 20261227160000 and 20261227100000. Output: ONE table, FAILURES FIRST. tests/medical-file-history-live-sql.cjs fails if the two bodies differ from the files, and runs this file on the real schema in PGlite.
begin;
savepoint medhist_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean); grant all on dry to public;
create temp table was(k text primary key, v text);
insert into was select 'policies', md5(string_agg(concat_ws('|', tablename, policyname, permissive, cmd, roles::text, qual, with_check), E'\n' order by tablename, policyname)) from pg_policies where schemaname = 'public' and tablename like 'patient%';
insert into was select 'grants', md5(string_agg(concat_ws('|', table_name, grantee, privilege_type), E'\n' order by table_name, grantee, privilege_type)) from information_schema.role_table_grants where table_schema = 'public' and table_name like 'patient%';
insert into was select 'triggers', count(*)::text from pg_trigger where not tgisinternal and tgname <> '_ro_wall';
create function pg_temp.act(p_uid uuid) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims', coalesce(json_build_object('sub', p_uid, 'role', 'authenticated')::text, ''), true); perform set_config('request.jwt.claim.sub', coalesce(p_uid::text, ''), true); end $$;
create function pg_temp.no(p_sql text) returns text language plpgsql as $$ declare n bigint; begin execute p_sql; get diagnostics n = row_count; return 'ok ' || n; exception when others then return sqlstate; end $$;
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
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
-- >>> END migration body <<<
create temp table who(k text primary key, uid uuid, aid uuid); grant select on who to public;
create function pg_temp.person(p_k text, p_role text, p_flag text default null) returns void language plpgsql as $$ declare u uuid := gen_random_uuid(); a uuid; mail text := 'medhist-' || p_k || '-' || left(u::text, 8) || '@example.invalid'; begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', mail, now(), now());
  execute format('insert into public.admins(user_id, email, name, role, active%s) values ($1, $2, $3, $4, true%s) returning id', ', ' || quote_ident(p_flag), case when p_flag is not null then ', true' end) into a using u, mail, 'حساب تجربة', p_role;
  if to_regclass('public.admin_branches') is not null then execute 'insert into public.admin_branches(admin_id, branch_id) select $1, public.default_branch_id() on conflict do nothing' using a; end if;
  insert into who values (p_k, u, a); end $$;
select pg_temp.person('archive', 'page_manager', 'has_archive_access'), pg_temp.person('gm', 'general_manager'), pg_temp.person('reception', 'reception'), pg_temp.person('reception_archive', 'reception', 'has_archive_access'), pg_temp.person('cs', 'customer_service'),
  pg_temp.person('nurse', 'nursing'), pg_temp.person('nurse_archive', 'nursing', 'has_archive_access'), pg_temp.person('head', 'head_nursing'), pg_temp.person('referred', 'sono_doctor', 'has_archive_view_only'), pg_temp.person('doctor', 'sono_doctor', 'has_archive_view_only');
create temp table ids(k text primary key, id uuid); grant select on ids to public;
do $$ declare p uuid; ph text; begin
  loop ph := '019' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'); exit when not exists (select 1 from public.patients q where psychcare.phone(q.phone) = psychcare.phone(ph)); end loop;
  insert into public.patients(full_name, phone, age, branch_id, created_by) values ('مريض تجربة سجل', ph, 30, public.default_branch_id(), (select aid from who where k = 'gm')) returning id into p; insert into ids values ('p', p);
end $$;
create function pg_temp.does(p_k text, p_sql text) returns text language plpgsql as $$ declare c text; begin
  perform pg_temp.act((select uid from who where k = p_k)); set local role authenticated; c := pg_temp.no(replace(p_sql, '$P', (select quote_literal(id) from ids where k = 'p'))); reset role; perform pg_temp.act(null); return c; end $$;
create function pg_temp.ask(p_k text, p_sql text) returns text language plpgsql as $$ declare c text; begin
  perform pg_temp.act((select uid from who where k = p_k)); set local role authenticated; begin execute replace(p_sql, '$P', (select quote_literal(id) from ids where k = 'p')) into c; exception when others then c := sqlstate; end; reset role; perform pg_temp.act(null); return c; end $$;
create function pg_temp.last() returns public.medical_history language sql as $$ select h from public.medical_history h where patient_id = (select id from ids where k = 'p') order by id desc limit 1 $$;
do $$ declare h public.medical_history; x text; n bigint; vis uuid; arch uuid := (select aid from who where k = 'archive'); begin
  x := pg_temp.does('archive', 'insert into public.patient_visits(patient_id, visit_date, complaint) values ($P, now(), ''أول'')'); h := pg_temp.last(); vis := h.row_id; insert into ids values ('v', vis);
  insert into dry values ('H1 an added visit: who, and no copy of the content', 'ok 1 add archive none', concat_ws(' ', x, h.op, case when h.actor = arch then 'archive' end, case when h.before is null and h.after is null then 'none' end), x = 'ok 1' and h.op = 'add' and h.actor = arch and h.before is null and h.after is null);
  x := pg_temp.does('archive', 'update public.patient_visits set complaint = ''تاني'' where patient_id = $P'); h := pg_temp.last();
  insert into dry values ('H2 a changed visit: only the changed field, old and new', '{"complaint": "أول"} {"complaint": "تاني"}', concat_ws(' ', h.before::text, h.after::text), coalesce(h.before = '{"complaint": "أول"}' and h.after = '{"complaint": "تاني"}' and h.actor = arch, false));
  select count(*) into n from public.medical_history; x := pg_temp.does('archive', 'update public.patient_visits set complaint = complaint where patient_id = $P');
  insert into dry select 'H3 a save that changes nothing writes nothing', '0', (count(*) - n)::text, count(*) = n from public.medical_history;
  x := pg_temp.does('archive', format('select public.medical_record_void(''patient_visits'', %L, '' '')', vis)); insert into dry values ('V1 no reason, no void', 'P0001', x, x = 'P0001');
  foreach x in array array['reception', 'cs', 'nurse', 'doctor'] loop insert into dry select 'V2 ' || x || ' could not delete a visit and cannot void it', '42501', z, z = '42501' from (select pg_temp.does(x, format('select public.medical_record_void(''patient_visits'', %L, ''سبب تجربة'')', vis)) z) q; end loop;
  insert into public.patient_visit_medications(visit_id, medicine_name, dosage, frequency_hours, duration_days, start_date, start_time) values (vis, 'دواء تجربة', '1', 8, 3, current_date, '08:00');
  x := pg_temp.does('archive', format('select public.medical_record_void(''patient_visits'', %L, ''سبب تجربة'')', vis));
  insert into dry select 'V3 a voided visit left the file and stayed in the history with its medicine and the reason', 'ok 1 | 0 | 2 2', concat_ws(' | ', x, (select count(*) from public.patient_visits where id = vis), count(*) || ' ' || count(*) filter (where reason = 'سبب تجربة' and actor = arch)),
    x = 'ok 1' and not exists (select 1 from public.patient_visits where id = vis) and count(*) = 2 and count(*) filter (where reason = 'سبب تجربة' and actor = arch) = 2 from public.medical_history where op = 'remove' and patient_id = (select id from ids where k = 'p');
  x := pg_temp.does('archive', 'insert into public.patient_lab_requests(patient_id, report_date, diagnosis) values ($P, current_date, ''تجربة'')'); x := pg_temp.does('archive', 'delete from public.patient_lab_requests where patient_id = $P'); h := pg_temp.last();
  insert into dry values ('V4 a delete from an older screen is kept in full, without a reason', 'ok 1 remove تجربة -', concat_ws(' ', x, h.op, h.before->>'diagnosis', coalesce(h.reason, '-')), coalesce(x = 'ok 1' and h.op = 'remove' and h.before->>'diagnosis' = 'تجربة' and h.reason is null, false));
  x := pg_temp.does('archive', 'insert into public.patient_psychology_sessions(patient_id, session_number, specialist_notes) values ($P, 1, ''أ'')'); x := pg_temp.does('archive', 'update public.patient_psychology_sessions set specialist_notes = ''ب'' where patient_id = $P');
  x := pg_temp.does('archive', 'insert into public.patient_speech_sessions(patient_id, session_number, goals) values ($P, 1, ''أ'')'); x := pg_temp.does('archive', 'update public.patient_speech_sessions set goals = ''ب'' where patient_id = $P');
  x := pg_temp.does('archive', 'insert into public.patient_development_assessments(patient_id, assessment_kind, created_by, updated_by) values ($P, ''behavior'', public.my_admin_id(), public.my_admin_id()), ($P, ''skills'', public.my_admin_id(), public.my_admin_id())');
  x := pg_temp.does('archive', 'update public.patient_development_assessments set details = jsonb_build_object(''note'', assessment_kind || ''-line'') where patient_id = $P');
  insert into public.patient_doctor_assignments(patient_id, doctor_id, assigned_by) values ((select id from ids where k = 'p'), (select aid from who where k = 'referred'), arch);
end $$;
insert into dry select 'R1 ' || x.k || ' reads: visits / psychology / speech / behaviour form / skills form', x.e, z, z = x.e from (values ('archive', 'true true true true true'), ('head', 'true true true true true'), ('gm', 'true true true false false'), ('reception', 'true false false false false'), ('cs', 'true false false false false'),
    ('reception_archive', 'true false false false true'), ('nurse_archive', 'true false false false true'), ('referred', 'true false false false false'), ('nurse', '42501'), ('doctor', '42501')) x(k, e),
  lateral (select pg_temp.ask(x.k, 'select (h->''rows'' @> ''[{"kind":"patient_visits"}]'')::text || '' '' || (h->''rows'' @> ''[{"kind":"patient_psychology_sessions"}]'')::text || '' '' || (h->''rows'' @> ''[{"kind":"patient_speech_sessions"}]'')::text
    || '' '' || (h::text like ''%behavior-line%'')::text || '' '' || (h::text like ''%skills-line%'')::text from public.medical_file_history($P) h') z) y;
insert into dry select 'R1b what the window says is closed (psychology speech behaviour open?): nursing with the flag, head nursing', 'false false false | true true true', z, z = 'false false false | true true true' from (select concat_ws(' | ', pg_temp.ask('nurse_archive', q), pg_temp.ask('head', q)) z
  from (select 'select concat_ws('' '', h->>''psychology'', h->>''speech'', h->>''behavior'') from public.medical_file_history($P) h'::text q) f) y;
insert into dry select 'R2 nobody reads or writes the table itself (archive account, signed-in)', '42501 42501 42501', z, z = '42501 42501 42501' from (select concat_ws(' ', pg_temp.does('archive', 'select 1 from public.medical_history'), pg_temp.does('archive', 'delete from public.medical_history'), pg_temp.does('archive', 'update public.medical_history set reason = null')) z) y;
insert into dry select 'R3 signed-out visitors run nothing', 'false', z, z = 'false' from (select bool_or(has_function_privilege('anon', f, 'execute'))::text z from unnest(array['public.medical_file_history(uuid,bigint)', 'public.medical_record_void(text,uuid,text)', 'public.medical_history_write()']) f) y;
insert into dry select 'G1 policies of the patient tables did not move', 'same', case when v = z then 'same' else 'differs' end, v = z from was, (select md5(string_agg(concat_ws('|', tablename, policyname, permissive, cmd, roles::text, qual, with_check), E'\n' order by tablename, policyname)) z from pg_policies where schemaname = 'public' and tablename like 'patient%') y where k = 'policies';
insert into dry select 'G2 grants of the patient tables did not move', 'same', case when v = z then 'same' else 'differs' end, v = z from was, (select md5(string_agg(concat_ws('|', table_name, grantee, privilege_type), E'\n' order by table_name, grantee, privilege_type)) z from information_schema.role_table_grants where table_schema = 'public' and table_name like 'patient%') y where k = 'grants';
insert into dry select 'G3 the history is on every medical table', '37', count(*)::text, count(*) = 37 from pg_trigger where tgname in ('zz_medical_history', 'zz_medical_history_removed');
-- the write cost here: 200 changes of the invented patient's session, with and without the trigger
do $$ declare t timestamptz; a numeric; b numeric; p uuid := (select id from ids where k = 'p'); n bigint; s bigint; begin
  alter table public.patient_psychology_sessions disable trigger zz_medical_history; t := clock_timestamp(); for i in 1 .. 200 loop update public.patient_psychology_sessions set session_goal = 'أ' || i where patient_id = p; end loop; a := extract(epoch from clock_timestamp() - t) * 1000;
  alter table public.patient_psychology_sessions enable trigger zz_medical_history; t := clock_timestamp(); for i in 1 .. 200 loop update public.patient_psychology_sessions set session_goal = 'ب' || i where patient_id = p; end loop; b := extract(epoch from clock_timestamp() - t) * 1000;
  insert into dry values ('I1 added time per change', 'INFO', round((b - a) / 200, 3) || ' ms', null);
  insert into dry select 'I2 size per line of history', 'INFO', coalesce(round(avg(pg_column_size(h))), 0) || ' bytes', null from public.medical_history h; end $$;
insert into dry select 'I3 rows that will be watched, all medical tables together', 'INFO', sum(n)::text, null from (select (xpath('/row/c/text()', query_to_xml(format('select count(*) c from %s', tgrelid::regclass), false, true, '')))[1]::text::bigint n from pg_trigger where tgname = 'zz_medical_history') z;
-- the rollback keeps a history with rows; here it is emptied first (inside this transaction only) so the table goes too
drop function pg_temp.last();
truncate public.medical_history;
-- >>> BEGIN rollback body (verbatim) <<<
set local lock_timeout = '5s';
do $$ declare r record; n bigint; begin
  for r in select tgrelid::regclass t, tgname from pg_trigger where tgname in ('zz_medical_history', 'zz_medical_history_removed') and not tgisinternal loop execute format('drop trigger %I on %s', r.tgname, r.t); end loop;
  drop function if exists public.medical_file_history(uuid, bigint);
  drop function if exists public.medical_record_void(text, uuid, text);
  drop function if exists public.medical_history_write();
  drop function if exists public.medical_history_value(jsonb);
  if to_regclass('public.medical_history') is not null then
    select count(*) into n from public.medical_history;
    if n = 0 then drop table public.medical_history; else raise notice 'medical_history kept: % rows', n; end if;
  end if;
end $$;
notify pgrst, 'reload schema';
-- >>> END rollback body <<<
insert into dry select 'Z1 rollback: functions, triggers and the empty table are gone', '0 0 true', z, z = '0 0 true' from (select concat_ws(' ', (select count(*) from pg_proc where proname in ('medical_file_history', 'medical_record_void', 'medical_history_write', 'medical_history_value')), (select count(*) from pg_trigger where tgname like 'zz_medical_history%'), (to_regclass('public.medical_history') is null)::text) z) y;
insert into dry select 'Z2 every other trigger is still there', v, z, v = z from was, (select count(*)::text z from pg_trigger where not tgisinternal and tgname <> '_ro_wall') y where k = 'triggers';
select step, expected, actual, case when ok then 'PASS' when ok is null and expected = 'INFO' then 'INFO' else 'FAIL' end result from dry order by case when ok then 2 when ok is null and expected = 'INFO' then 1 else 0 end, step;
rollback;
