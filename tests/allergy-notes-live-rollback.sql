-- Live dry-run of 20261224320000_allergy_notes_safety.sql. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. Only invented rows made here are written;
-- no real patient, note or drug name is read out: the INFO rows are COUNTS only. No visit is ended and nothing is sent: doctor_day is called with random appointment ids, so it can
-- only be refused. «Today's case» is answered for the invented patient only, inside this transaction.
-- Output: ONE table, FAILURES FIRST. tests/allergy-notes-live-sql.cjs fails if the two bodies differ from the files, and runs this file on PGlite.
begin;
savepoint allergy_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean); grant all on dry to public;
create temp table was as select md5(pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure)) dd;
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.patient_allergy_state(uuid)') is not null or to_regprocedure('clinic_reception.doctor_day_before_notes(text,jsonb)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.doctor_day(text,jsonb)') is null or to_regprocedure('public.doctor_day_case_patient(uuid)') is null or to_regprocedure('clinic_reception.doctor_day_own(uuid)') is null
     or to_regprocedure('public.report_my_doctor_keys()') is null or to_regprocedure('public.patient_in_scope(uuid)') is null or to_regprocedure('public.instinct_not_ai()') is null
     or to_regclass('public.patient_medical_profile') is null or to_regclass('clinic_reception.visit_triage') is null then raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'doctor_visit_notes' and column_name = 'diagnosis_icd_code') then
    raise exception 'طبّق 20261221310000 أولًا'; end if;
end $$;

-- ---------------------------------------------------------------- tables
create table if not exists public.patient_allergy_records(
  id bigint generated always as identity primary key,
  patient_id uuid not null references public.patients(id) on delete cascade,
  state text not null check (state in ('drug', 'none')),
  drug text check (length(drug) between 1 and 200),
  seen jsonb not null default '{}',
  author_id uuid not null references public.admins(id),
  author_name text not null default '',
  created_at timestamptz not null default now(),
  check ((state = 'drug') = (drug is not null))
);
create index if not exists patient_allergy_records_patient_idx on public.patient_allergy_records(patient_id, id desc);
alter table public.patient_allergy_records enable row level security;
revoke all on public.patient_allergy_records from public, anon, authenticated;

create table if not exists clinic_reception.doctor_visit_note_addenda(
  id uuid primary key,
  appointment_id uuid not null references clinic_reception.doctor_visit_notes(appointment_id) on delete cascade,
  body text not null check (length(body) between 1 and 2000),
  author_id uuid not null references public.admins(id),
  author_name text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists doctor_visit_note_addenda_idx on clinic_reception.doctor_visit_note_addenda(appointment_id, created_at);
alter table clinic_reception.doctor_visit_note_addenda enable row level security;
revoke all on clinic_reception.doctor_visit_note_addenda from public, anon, authenticated;

-- ---------------------------------------------------------------- reading the old words
create function public.allergy_norm(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select btrim(regexp_replace(translate(regexp_replace(lower(coalesce(p, '')), '[' || chr(1611) || '-' || chr(1618) || chr(1600) || ']', '', 'g'), 'أإآةى', 'اااهي'), '[[:space:][:punct:]،؛؟]+', ' ', 'g'))
$$;
-- 'drug' = the drug-allergy box under any of its names; 'other' = an allergy written out («حساسية من …»); null = something else
create function public.allergy_key(p text) returns text language sql immutable set search_path = pg_catalog, public as $$
  select case when n in ('drug allergies', 'drug allergy') or n ~ '^حساسيه (من |ضد )?(ال)?(ادويه|دواء|ادويا)$' then 'drug' when n ~ '^حساسيه (من|ضد) .' then 'other' end
    from (select public.allergy_norm(p) n) z
$$;
-- «لا يوجد» and its like, when that is ALL that was written
create function public.allergy_none(p text) returns boolean language sql immutable set search_path = pg_catalog, public as $$
  select public.allergy_norm(p) ~ '^(لا|لا يوجد|لا توجد|لايوجد|لاتوجد|مفيش|مافيش|no|none|nil|nka|nkda)( (اي )?(حساسيه|allergy|allergies)( (من|ضد) (اي )?(ال)?(ادويه|دواء))?)?$'
$$;
revoke all on function public.allergy_norm(text), public.allergy_key(text), public.allergy_none(text) from public, anon, authenticated;

-- ---------------------------------------------------------------- the state (no access check here: not granted)
create function public.patient_allergy_core(p_patient uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare cc jsonb; last public.patient_allergy_records; items jsonb; marked boolean; allticked boolean; keys jsonb; askd timestamptz; st text; names text; seen jsonb; rec boolean;
begin
  select chronic_conditions into cc from public.patient_medical_profile where patient_id = p_patient;
  if cc is null or jsonb_typeof(cc) <> 'array' then cc := '[]'; end if;
  select * into last from public.patient_allergy_records where patient_id = p_patient and state = 'none' order by id desc limit 1;
  seen := coalesce(last.seen, '{}');
  rec := exists (select 1 from public.patient_allergy_records where patient_id = p_patient);

  with t as (select x->>'name' nm, public.allergy_key(x->>'name') k, btrim(coalesce(x->>'medication', '')) med from jsonb_array_elements(cc) x
              where jsonb_typeof(x) = 'object' and lower(coalesce(x->>'has', '')) in ('true', 'yes', '1', 'نعم') and nullif(btrim(x->>'name'), '') is not null)
  select coalesce(bool_or(k = 'drug'), false), count(distinct public.allergy_norm(nm)) >= 7, coalesce(jsonb_agg(distinct nm) filter (where k is not null), '[]')
    into marked, allticked, keys from t;
  marked := marked and not coalesce((seen->>'marked')::boolean, false);

  with w as (
    select 1 o, r.drug txt, 'doctor' src, r.author_name who, r.created_at at from public.patient_allergy_records r where r.patient_id = p_patient and r.state = 'drug' and r.id > coalesce(last.id, 0)
    union all
    select 2, v.txt, 'file', null, null from (select case public.allergy_key(x->>'name') when 'drug' then btrim(coalesce(x->>'medication', '')) when 'other' then btrim(x->>'name') end txt
        from jsonb_array_elements(cc) x where jsonb_typeof(x) = 'object' and lower(coalesce(x->>'has', '')) in ('true', 'yes', '1', 'نعم')) v
     where not exists (select 1 from jsonb_array_elements_text(coalesce(seen->'names', '[]')) s where public.allergy_norm(s) = public.allergy_norm(v.txt))
    union all
    select 3, btrim(t.allergies), 'triage', null, t.updated_at from clinic_reception.visit_triage t join clinic_reception.patients rp on rp.id = t.patient_id
        join clinic_reception.workspaces w on w.id = t.workspace_id
     where rp.patient_id = p_patient and w.mode = 'live' and (last.id is null or t.updated_at > last.created_at)),
  u as (select distinct on (public.allergy_norm(txt)) * from w where public.allergy_norm(txt) not in ('', '0') and not public.allergy_none(txt) order by public.allergy_norm(txt), o, at desc)
  select coalesce(jsonb_agg(jsonb_build_object('text', txt, 'from', src, 'by', who, 'at', to_char(at at time zone 'Africa/Cairo', 'YYYY-MM-DD')) order by o, at desc), '[]'), string_agg(txt, '، ' order by o, at desc)
    into items, names from u;

  if last.id is null then   -- «لا يوجد» written in the pre-examination is somebody's answer too
    select t.updated_at into askd from clinic_reception.visit_triage t join clinic_reception.patients rp on rp.id = t.patient_id join clinic_reception.workspaces w on w.id = t.workspace_id
     where rp.patient_id = p_patient and w.mode = 'live' and public.allergy_none(t.allergies) order by t.updated_at desc limit 1;
  end if;
  st := case when jsonb_array_length(items) > 0 then 'known' when marked and allticked then 'review' when marked then 'marked' when last.id is not null or askd is not null then 'none' else 'not_asked' end;

  return jsonb_build_object('state', st, 'items', items, 'marked', marked, 'review', marked and allticked and not rec, 'file_names', keys,
    'none', case when st = 'none' then jsonb_build_object('by', last.author_name, 'from', case when last.id is null then 'triage' else 'doctor' end,
              'at', to_char(coalesce(last.created_at, askd) at time zone 'Africa/Cairo', 'YYYY-MM-DD'), 'before', coalesce(seen->'names', '[]')) end,
    -- the wording, once for every screen: `text` for the doctor's screens (فصحى), `text_file` for the patient file
    'text', case st when 'known' then 'مسجَّل: ' || names when 'review' then 'تحتاج إلى مراجعة: كل خانات التاريخ الصحي معلَّمة، ومنها حساسية الأدوية. اسأل المريض.'
              when 'marked' then 'حساسية أدوية معلَّمة في الملف بدون اسم الدواء. اسأل المريض.' when 'none' then 'لا حساسية من الأدوية (سُئل المريض).' else 'لم يُسأل المريض عن حساسية الأدوية.' end,
    'text_file', case st when 'known' then 'مسجَّل: ' || names when 'review' then 'محتاج مراجعة — كل الخانات متعلّم عليها، اسأل المريض'
              when 'marked' then 'متعلّم عليه حساسية أدوية — اسأل المريض' when 'none' then 'مفيش حساسية (اتسأل)' else 'ما اتسألش' end);
end $$;
revoke all on function public.patient_allergy_core(uuid) from public, anon, authenticated;

-- who: 'read' / 'record'
create function public.patient_allergy_can(p_patient uuid, p_what text) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and p_patient is not null and public.instinct_not_ai() and (public.patient_branch_ids() is null or public.patient_in_scope(p_patient))
    and coalesce(public.doctor_day_case_patient(p_patient) or public.is_assigned_doctor_for_patient(p_patient)
      or case when p_what = 'record' then public.has_role('sono_doctor') and public.has_archive_access()
              else public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads() or public.can_manage_all_content() end, false)
$$;
revoke all on function public.patient_allergy_can(uuid, text) from public, anon, authenticated;

create function public.patient_allergy_state(p_patient uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if not public.patient_allergy_can(p_patient, 'read') then raise exception 'لا يمكنك قراءة ملف هذا المريض' using errcode = '42501'; end if;
  return public.patient_allergy_core(p_patient) || jsonb_build_object('can_record', public.patient_allergy_can(p_patient, 'record'));
end $$;
revoke all on function public.patient_allergy_state(uuid) from public, anon;
grant execute on function public.patient_allergy_state(uuid) to authenticated;

create function public.patient_allergy_record(p_patient uuid, p_state text, p_drug text default null, p_confirm boolean default false) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); cur jsonb; v_drug text := btrim(regexp_replace(coalesce(p_drug, ''), '[[:space:]]+', ' ', 'g')); known jsonb; last public.patient_allergy_records; mk boolean;
begin
  if not public.patient_allergy_can(p_patient, 'record') then raise exception 'تسجيل الحساسية للطبيب المعالج فقط' using errcode = '42501'; end if;
  if p_state is null or p_state not in ('drug', 'none') then raise exception 'اختر: حساسية من دواء، أو لا حساسية بعد سؤال المريض'; end if;
  perform pg_advisory_xact_lock(hashtextextended('patient_allergy:' || p_patient, 0));
  cur := public.patient_allergy_core(p_patient);
  select coalesce(jsonb_agg(x->>'text'), '[]') into known from jsonb_array_elements(cur->'items') x;
  select * into last from public.patient_allergy_records where patient_id = p_patient order by id desc limit 1;
  mk := (cur->>'marked')::boolean;
  if p_state = 'drug' then
    if public.allergy_norm(v_drug) in ('', '0') or public.allergy_none(v_drug) then raise exception 'اكتب اسم الدواء'; end if;
    if length(v_drug) > 200 then raise exception 'اسم الدواء أطول من 200 حرف'; end if;
    -- the same name again after it is already recorded by a doctor: nothing new to write
    if exists (select 1 from jsonb_array_elements(cur->'items') x where x->>'from' = 'doctor' and public.allergy_norm(x->>'text') = public.allergy_norm(v_drug)) then return public.patient_allergy_state(p_patient); end if;
  else
    if jsonb_array_length(known) > 0 and not coalesce(p_confirm, false) then return public.patient_allergy_state(p_patient) || jsonb_build_object('confirm', known); end if;
    -- what an earlier «none» had already answered stays answered
    if last.id is not null then
      select known || coalesce(jsonb_agg(s), '[]') into known from (select distinct s from public.patient_allergy_records r, jsonb_array_elements_text(coalesce(r.seen->'names', '[]')) s where r.patient_id = p_patient and r.state = 'none') q where not known ? s;
      mk := mk or exists (select 1 from public.patient_allergy_records r where r.patient_id = p_patient and r.state = 'none' and (r.seen->>'marked')::boolean);
    end if;
  end if;
  insert into public.patient_allergy_records(patient_id, state, drug, seen, author_id, author_name, created_at)
    values (p_patient, p_state, case when p_state = 'drug' then v_drug end, jsonb_build_object('names', known, 'marked', mk), me, coalesce((select name from public.admins where id = me), ''), clock_timestamp());
  return public.patient_allergy_state(p_patient);
end $$;
revoke all on function public.patient_allergy_record(uuid, text, text, boolean) from public, anon;
grant execute on function public.patient_allergy_record(uuid, text, text, boolean) to authenticated;

-- ---------------------------------------------------------------- the doctor's sheet
alter function public.doctor_day(text, jsonb) rename to doctor_day_before_notes;
alter function public.doctor_day_before_notes(text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.doctor_day_before_notes(text, jsonb) from public, anon, authenticated;

-- the notes of the same patient's EARLIER visits that the caller may read: visits to himself, or notes he wrote (p_appointment = his appointment of today)
create function clinic_reception.doctor_past_notes(p_appointment uuid) returns setof clinic_reception.doctor_visit_notes
language sql stable security definer set search_path = pg_catalog, public as $$
  select n.* from clinic_reception.appointments a join clinic_reception.appointments o on o.patient_id = a.patient_id and o.id <> a.id and o.starts_at < a.starts_at
    join clinic_reception.doctor_visit_notes n on n.appointment_id = o.id join clinic_reception.providers pr on pr.id = o.provider_id
   where a.id = p_appointment and clinic_reception.doctor_day_own(a.id) and coalesce(o.source, '') <> 'sandbox'
     and (n.author_id = public.my_admin_id() or pr.doctor_key in (select k from public.report_my_doctor_keys() k))
$$;
revoke all on function clinic_reception.doctor_past_notes(uuid) from public, anon, authenticated;

create function public.doctor_day(p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'); r jsonb; me uuid; appt uuid; old_id uuid; tok uuid; txt text; saved boolean := false; own boolean := false;
begin
  if p_action = 'done' then
    begin appt := nullif(p->>'appointment_id', '')::uuid; exception when others then appt := null; end;
    own := public.my_admin_id() is not null and coalesce(clinic_reception.doctor_day_own(appt), false);
  end if;
  if p_action = 'done' and btrim(coalesce(p->>'note', '') || coalesce(p->>'diagnosis', '')) <> '' then
    -- pressed again after a refused end: the same text is not a new revision
    if not (own and exists (select 1 from clinic_reception.doctor_visit_notes n where n.appointment_id = appt and n.note = left(btrim(coalesce(p->>'note', '')), 2000) and n.diagnosis = left(btrim(coalesce(p->>'diagnosis', '')), 500)
         and coalesce(n.diagnosis_icd_code, '') = case when btrim(coalesce(p->>'diagnosis', '')) = '' then '' else upper(btrim(coalesce(p->>'diagnosis_icd_code', ''))) end)) then
      perform clinic_reception.doctor_day_before_notes('note_save', p);   -- refused here = nothing is saved and nothing ends
    end if;
    saved := true;
  end if;
  if p_action = 'done' and own and coalesce(p->>'keep', '') = 'true' then
    begin r := clinic_reception.doctor_day_before_notes('done', p);
    exception when others then   -- only the ending is undone; what the doctor wrote stays
      r := jsonb_build_object('ok', false, 'ended', false, 'reason', case when sqlerrm ~ '[ء-ي]' then sqlerrm end, 'closed', exists (select 1 from clinic_reception.visits v where v.appointment_id = appt and v.status = 'completed'));
    end;
    if saved then r := coalesce(r, '{}') || jsonb_build_object('note_saved', true); end if;
    return r;
  end if;
  if p_action is distinct from 'note_addendum' then
    r := clinic_reception.doctor_day_before_notes(p_action, p);   -- every check of the previous body comes first
    if saved then r := coalesce(r, '{}') || jsonb_build_object('note_saved', true); end if;
    if p_action = 'patient' then
      r := r || jsonb_build_object('past_notes', (select coalesce(jsonb_agg(jsonb_build_object('appointment_id', n.appointment_id,
          'day', to_char(o.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'), 'service', s.name, 'note', n.note, 'diagnosis', n.diagnosis, 'diagnosis_icd_code', n.diagnosis_icd_code,
          'addenda', (select coalesce(jsonb_agg(jsonb_build_object('body', d.body, 'by', d.author_name, 'day', to_char(d.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD')) order by d.created_at), '[]')
                        from clinic_reception.doctor_visit_note_addenda d where d.appointment_id = n.appointment_id)) order by o.starts_at desc), '[]')
        from clinic_reception.doctor_past_notes((p->>'appointment_id')::uuid) n join clinic_reception.appointments o on o.id = n.appointment_id left join clinic_reception.services s on s.id = o.service_id));
    end if;
    return r;
  end if;

  me := public.my_admin_id();
  if me is null then raise exception 'يرجى تسجيل الدخول' using errcode = '42501'; end if;
  begin appt := (p->>'appointment_id')::uuid; old_id := (p->>'note_appointment_id')::uuid; tok := (p->>'token')::uuid; exception when others then raise exception 'طلب غير صالح'; end;
  if tok is null or not exists (select 1 from clinic_reception.doctor_past_notes(appt) n where n.appointment_id = old_id) then
    raise exception 'هذه الملاحظة ليست من ملاحظاتك على مريض من حالاتك اليوم' using errcode = '42501'; end if;
  txt := btrim(coalesce(p->>'body', ''));
  if txt = '' then raise exception 'اكتب الملحق'; end if;
  if length(txt) > 2000 then raise exception 'الملحق أطول من 2000 حرف'; end if;
  insert into clinic_reception.doctor_visit_note_addenda(id, appointment_id, body, author_id, author_name)
    values (tok, old_id, txt, me, coalesce((select name from public.admins where id = me), '')) on conflict (id) do nothing;   -- pressed twice: once
  return jsonb_build_object('ok', true, 'by', (select name from public.admins where id = me), 'day', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD'));
end $$;
revoke all on function public.doctor_day(text, jsonb) from public, anon;
grant execute on function public.doctor_day(text, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- system-supervisor write wall (#1605): the new tables get the `_ro_wall` trigger when the wall is present
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- >>> END migration body <<<
insert into dry select 'A1 anon refused, staff allowed (state, record, doctor_day)', 'false true', x, x = 'false true' from (select bool_or(has_function_privilege('anon', f, 'execute'))::text || ' ' || bool_and(has_function_privilege('authenticated', f, 'execute'))::text x
  from unnest(array['public.patient_allergy_state(uuid)', 'public.patient_allergy_record(uuid,text,text,boolean)', 'public.doctor_day(text,jsonb)']) f) z;
insert into dry select 'A2 the helpers and the two tables are closed to staff', '0', count(*)::text, count(*) = 0 from (select 1 from unnest(array['public.patient_allergy_core(uuid)', 'public.patient_allergy_can(uuid,text)', 'clinic_reception.doctor_past_notes(uuid)', 'clinic_reception.doctor_day_before_notes(text,jsonb)']) f where has_function_privilege('authenticated', f, 'execute')
  union all select 1 from unnest(array['public.patient_allergy_records', 'clinic_reception.doctor_visit_note_addenda']) t where has_table_privilege('authenticated', t, 'select,insert,update,delete')) z;
insert into dry select 'A3 the read-only supervisor wall is on the two tables', '2', count(*)::text, count(*) = 2 from pg_trigger where tgname = '_ro_wall' and tgrelid in ('public.patient_allergy_records'::regclass, 'clinic_reception.doctor_visit_note_addenda'::regclass);
insert into dry select 'A4 the previous doctor_day is kept word for word', 'same', case when md5(replace(pg_get_functiondef('clinic_reception.doctor_day_before_notes(text,jsonb)'::regprocedure), 'clinic_reception.doctor_day_before_notes(', 'public.doctor_day(')) = dd then 'same' else 'differs' end,
  md5(replace(pg_get_functiondef('clinic_reception.doctor_day_before_notes(text,jsonb)'::regprocedure), 'clinic_reception.doctor_day_before_notes(', 'public.doctor_day(')) = dd from was;
-- counts only
insert into dry select 'I1 files by allergy state (among files with a medical profile)', 'INFO', string_agg(s || ' ' || n, ', ' order by s), null from (select public.patient_allergy_core(patient_id)->>'state' s, count(*) n from public.patient_medical_profile group by 1) z;
insert into dry select 'I2 files with a drug-allergy box ticked, under an old name / under the new one', 'INFO', count(distinct patient_id) filter (where nm <> 'drug_allergies') || ' / ' || count(distinct patient_id) filter (where nm = 'drug_allergies'), null
  from (select mp.patient_id, x->>'name' nm from public.patient_medical_profile mp, jsonb_array_elements(case when jsonb_typeof(mp.chronic_conditions) = 'array' then mp.chronic_conditions else '[]' end) x where jsonb_typeof(x) = 'object' and lower(coalesce(x->>'has', '')) in ('true', 'yes', '1', 'نعم') and public.allergy_key(x->>'name') = 'drug') z;
insert into dry select 'I3 a ticked box whose name speaks of an allergy but is not mapped (names not shown)', 'INFO', count(*)::text, null
  from public.patient_medical_profile mp, jsonb_array_elements(case when jsonb_typeof(mp.chronic_conditions) = 'array' then mp.chronic_conditions else '[]' end) x where jsonb_typeof(x) = 'object' and lower(coalesce(x->>'has', '')) in ('true', 'yes', '1', 'نعم') and public.allergy_norm(x->>'name') ~ 'حساسي|allerg' and public.allergy_key(x->>'name') is null;
insert into dry select 'I4 pre-examinations: allergy text written / of them «none»', 'INFO', count(*) filter (where nullif(btrim(allergies), '') is not null) || ' / ' || count(*) filter (where public.allergy_none(allergies)), null from clinic_reception.visit_triage;
insert into dry select 'I5 doctor notes stored', 'INFO', count(*)::text, null from clinic_reception.doctor_visit_notes;
create function pg_temp.act(p_uid uuid) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims', coalesce(json_build_object('sub', p_uid, 'role', 'authenticated')::text, ''), true); perform set_config('request.jwt.claim.sub', coalesce(p_uid::text, ''), true); end $$;
create function pg_temp.no(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'ALLOWED'; exception when others then return sqlstate || ' ' || sqlerrm; end $$;
-- An invented patient the way the live guards want it: a name of letters only, an age, and a phone nobody has («019» is no operator's prefix). The branch is given
-- here because it can never change afterwards.
create function pg_temp.patient(p_name text, p_branch uuid) returns uuid language plpgsql as $$ declare ph text; r uuid; begin
  loop ph := '019' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'); exit when not exists (select 1 from public.patients p where psychcare.phone(p.phone) = psychcare.phone(ph)); end loop;
  insert into public.patients(full_name, phone, age, branch_id, created_by) values (p_name, ph, 30, p_branch, public.my_admin_id()) returning id into r; return r; end $$;
create or replace function public.doctor_day_case_patient(p_patient uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p_patient is not null and p_patient = nullif(current_setting('t.case', true), '')::uuid and auth.uid() = nullif(current_setting('t.doc', true), '')::uuid $$;
do $$
declare boss uuid; boss_admin uuid; doc uuid; rec uuid; p1 uuid; p2 uuid; js jsonb; x text; br uuid[]; home uuid; old_cc jsonb; r record;
  allbox jsonb := (select jsonb_agg(jsonb_build_object('name', n, 'has', true, 'medication', '')) from unnest(array['التدخين','الضغط','السكر','الغدة الدرقية','أمراض الكلي','أورام','حساسية من الادوية']) n);
begin
  select xr_a.id, xr_a.user_id into boss_admin, boss from public.admins xr_a where xr_a.active and xr_a.role = 'super_admin' and xr_a.user_id is not null order by xr_a.created_at, xr_a.id limit 1;
  if boss is null then raise exception 'no super_admin account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, signed in, no privileged extra role
  select xr_a.user_id into doc from public.admins xr_a where xr_a.active and xr_a.role = 'sono_doctor' and xr_a.user_id is not null and not coalesce(xr_a.has_archive_access, false)
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception')) order by xr_a.created_at, xr_a.id limit 1;
  select xr_a.user_id into rec from public.admins xr_a where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','sono_doctor')) order by xr_a.created_at, xr_a.id limit 1;
  if doc is null or rec is null then raise exception 'no plain doctor / reception account to test with'; end if;
  perform pg_temp.act(doc); br := public.patient_branch_ids(); home := coalesce(br[1], public.default_branch_id());
  perform pg_temp.act(boss); if public.patient_branch_ids() is not null and not (home = any(public.patient_branch_ids())) then delete from public.admin_active_branch where admin_id = boss_admin; end if;
  p1 := pg_temp.patient('مريض اختبار تراجع حساسية أول', home); p2 := pg_temp.patient('مريض اختبار تراجع حساسية ثان', home);
  perform set_config('t.case', p1::text, true); perform set_config('t.doc', doc::text, true); perform pg_temp.act(doc);
  for r in select * from (values (1, '[]'::jsonb, 'not_asked'), (2, '[{"name":"حساسية من الادوية","has":true}]', 'marked'), (3, '[{"name":"حساسية من الادوية","has":true,"medication":"دواء تجريبي د"}]', 'known'), (4, allbox, 'review')) v(i, cc, want) loop
    insert into public.patient_medical_profile(patient_id, chronic_conditions) values (p1, r.cc) on conflict (patient_id) do update set chronic_conditions = excluded.chronic_conditions;
    set local role authenticated; js := public.patient_allergy_state(p1); reset role;
    insert into dry values ('B' || r.i || ' the state', r.want, js->>'state', js->>'state' = r.want);
  end loop;
  select chronic_conditions into old_cc from public.patient_medical_profile where patient_id = p1;
  set local role authenticated; js := public.patient_allergy_record(p1, 'none'); reset role; insert into dry values ('C1 the doctor of today''s case records «none» after asking', 'none doctor', (js->>'state') || ' ' || (js#>>'{none,from}'), js->>'state' = 'none' and js#>>'{none,from}' = 'doctor');
  set local role authenticated; js := public.patient_allergy_record(p1, 'drug', 'Demo Drug Z'); reset role; insert into dry values ('C2 then a drug', 'known Demo Drug Z', (js->>'state') || ' ' || coalesce(js#>>'{items,0,text}', ''), js->>'state' = 'known' and js#>>'{items,0,text}' = 'Demo Drug Z');
  set local role authenticated; js := public.patient_allergy_record(p1, 'none'); reset role; insert into dry values ('C3 «none» over a name asks first', 'known, confirm', (js->>'state') || case when js ? 'confirm' then ', confirm' else '' end, js->>'state' = 'known' and js ? 'confirm');
  insert into dry select 'C4 dated, with the author; two records', '2', count(*)::text, count(*) = 2 and bool_and(author_id is not null and created_at is not null) from public.patient_allergy_records where patient_id = p1;
  insert into dry select 'C5 the old record is not changed', 'same', case when chronic_conditions = old_cc then 'same' else 'changed' end, chronic_conditions = old_cc from public.patient_medical_profile where patient_id = p1;
  set local role authenticated; x := pg_temp.no(format('select public.patient_allergy_state(%L)', p2)); reset role; insert into dry values ('D1 a doctor, a patient who is not his', '42501', x, x like '42501%');
  set local role authenticated; x := pg_temp.no('select public.doctor_day(''list'', ''{}'')'); reset role; insert into dry values ('D2 the doctor''s list still answers', 'ALLOWED', x, x = 'ALLOWED');
  set local role authenticated; x := pg_temp.no(format('select public.doctor_day(''done'', jsonb_build_object(''appointment_id'', %L, ''note'', ''x''))', gen_random_uuid())); reset role; insert into dry values ('D3 ending a visit that is not his, with a note', '42501', x, x like '42501%');
  set local role authenticated; x := pg_temp.no(format('select public.doctor_day(''note_addendum'', jsonb_build_object(''appointment_id'', %L, ''note_appointment_id'', %L, ''body'', ''x'', ''token'', %L))', gen_random_uuid(), gen_random_uuid(), gen_random_uuid())); reset role; insert into dry values ('D4 an addendum to a note that is not his', '42501', x, x like '42501%');
  perform pg_temp.act(rec);
  set local role authenticated; x := pg_temp.no(format('select public.patient_allergy_record(%L, ''none'')', p1)); reset role; insert into dry values ('E1 reception cannot record', '42501', x, x like '42501%');
  set local role authenticated; x := pg_temp.no(format('select public.doctor_day(''patient'', jsonb_build_object(''appointment_id'', %L))', gen_random_uuid())); reset role; insert into dry values ('E2 reception cannot open the notes', '42501', x, x like '42501%');
  set local role authenticated; x := pg_temp.no('select 1 from clinic_reception.doctor_visit_notes'); reset role; insert into dry values ('E3 nor read the table', '42501', x, x like '42501%');
  perform pg_temp.act(null);
  delete from public.patient_allergy_records where patient_id in (p1, p2);
end $$;
-- «إنهاء الكشف» refused because the service is not executed (owner 2026-12-25): on ONE open visit of a plain doctor account with a service still to execute, chosen inside and never printed. When it is not
-- of today its hour is moved to now inside this transaction. Everything goes with the ROLLBACK; the messages table is only counted. No such visit → the INFO row says so.
do $$
declare c record; js jsonb; x text; other uuid; ok boolean := false; n0 text; n1 text;
begin
  if to_regclass('clinic_reception.outbox') is null or to_regclass('clinic_people.people') is null then insert into dry values ('K0 a refused end of a visit', 'INFO', 'tables missing: not run', null); return; end if;
  for c in select a.id ap, v.id vis, u.user_id who, u.id adm from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
      join clinic_reception.providers pr on pr.id = a.provider_id join clinic_people.people pe on pe.doctor_key = pr.doctor_key join public.admins u on u.id = pe.admin_id
     where v.status = 'open' and a.status = 'arrived' and coalesce(a.source, '') <> 'sandbox' and u.active and u.role = 'sono_doctor' and u.user_id is not null and exists (select 1 from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered')
       and not exists (select 1 from clinic_reception.doctor_visit_notes n where n.appointment_id = a.id)
       and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = u.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','customer_service')) order by a.starts_at desc, a.id limit 60 loop
    perform pg_temp.act(c.who); ok := clinic_reception.doctor_day_own(c.ap);
    if not ok then x := pg_temp.no(format('update clinic_reception.appointments set starts_at = now(), ends_at = now() + interval ''10 minutes'' where id = %L', c.ap)); ok := clinic_reception.doctor_day_own(c.ap); end if;
    exit when ok;
  end loop;
  if not ok then insert into dry values ('K0 a refused end of a visit', 'INFO', 'no open visit of a plain doctor account to try: not run', null); return; end if;
  select concat_ws('/', (select count(*) from clinic_reception.outbox), (select count(*) from clinic_reception.commands), (select count(*) from clinic_reception.audit)) into n0;
  for i in 1..2 loop set local role authenticated; js := public.doctor_day('done', jsonb_build_object('appointment_id', c.ap, 'note', 'نص تجربة تراجع', 'diagnosis', '', 'keep', true, 'missing_ack', true, 'token', gen_random_uuid())); reset role; end loop;
  select concat_ws('/', (select count(*) from clinic_reception.outbox), (select count(*) from clinic_reception.commands), (select count(*) from clinic_reception.audit)) into n1;
  insert into dry values ('K1 refused twice: the answer says so, with the reason', 'false true reason', (js->>'ended') || ' ' || (js->>'note_saved') || case when js->>'reason' is null then '' else ' reason' end, js->>'ended' = 'false' and js->>'note_saved' = 'true' and js->>'reason' is not null);
  insert into dry select 'K2 the text is saved once', '1 revision 1', count(*) || ' revision ' || max(revision), count(*) = 1 and max(revision) = 1 and max(note) = 'نص تجربة تراجع' from clinic_reception.doctor_visit_notes where appointment_id = c.ap;
  insert into dry select 'K3 the visit is still open and with the doctor', 'open arrived', v.status || ' ' || a.status, v.status = 'open' and a.status = 'arrived' from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = c.vis;
  insert into dry values ('K4 no message, command or audit of an ending', 'same', case when n0 = n1 then 'same' else 'differs' end, n0 = n1);
  select u.user_id into other from public.admins u join clinic_people.people pe on pe.admin_id = u.id where u.active and u.role = 'sono_doctor' and u.user_id is not null and u.id <> c.adm and pe.doctor_key is distinct from (select doctor_key from clinic_people.people where admin_id = c.adm limit 1)
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = u.id) order by u.id limit 1;
  if other is not null then perform pg_temp.act(other); set local role authenticated; x := pg_temp.no(format('select public.doctor_day(''done'', jsonb_build_object(''appointment_id'', %L, ''note'', ''x'', ''keep'', true))', c.ap)); reset role;
    insert into dry select 'K6 another doctor: refused, nothing saved', '42501 same', left(x, 5) || case when max(note) = 'نص تجربة تراجع' then ' same' else ' changed' end, x like '42501%' and max(note) = 'نص تجربة تراجع' from clinic_reception.doctor_visit_notes where appointment_id = c.ap; perform pg_temp.act(c.who); end if;
  x := pg_temp.no(format('update clinic_reception.orders set status = ''cancelled'' where visit_id = %L and status = ''ordered''', c.vis));
  if x <> 'ALLOWED' then insert into dry values ('K7 pressed again when nothing is left to execute', 'INFO', 'the test could not clear the service: not run', null); return; end if;
  set local role authenticated; js := public.doctor_day('done', jsonb_build_object('appointment_id', c.ap, 'note', 'نص تجربة تراجع', 'diagnosis', '', 'keep', true, 'missing_ack', true, 'token', gen_random_uuid())); reset role;
  insert into dry select 'K7 pressed again when nothing is left to execute: ended, no second note', 'completed 1 revision 1', v.status || ' ' || (select count(*) || ' revision ' || max(revision) from clinic_reception.doctor_visit_notes where appointment_id = c.ap), v.status = 'completed' and js->>'ended' is null and (select count(*) = 1 and max(revision) = 1 from clinic_reception.doctor_visit_notes where appointment_id = c.ap) from clinic_reception.visits v where v.id = c.vis;
  perform pg_temp.act(null);
end $$;
-- >>> BEGIN rollback body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.doctor_day_before_notes(text,jsonb)') is not null then
    drop function if exists public.doctor_day(text, jsonb);
    alter function clinic_reception.doctor_day_before_notes(text, jsonb) set schema public;
    alter function public.doctor_day_before_notes(text, jsonb) rename to doctor_day;
    revoke all on function public.doctor_day(text, jsonb) from public, anon;
    grant execute on function public.doctor_day(text, jsonb) to authenticated;
  end if;
end $$;
drop function if exists clinic_reception.doctor_past_notes(uuid);
drop function if exists public.patient_allergy_record(uuid, text, text, boolean);
drop function if exists public.patient_allergy_state(uuid);
drop function if exists public.patient_allergy_can(uuid, text);
drop function if exists public.patient_allergy_core(uuid);
drop function if exists public.allergy_none(text);
drop function if exists public.allergy_key(text);
drop function if exists public.allergy_norm(text);
do $$ declare t text; n bigint; begin
  foreach t in array array['public.patient_allergy_records', 'clinic_reception.doctor_visit_note_addenda'] loop
    if to_regclass(t) is null then continue; end if;
    execute 'select count(*) from ' || t into n;
    if n = 0 then execute 'drop table ' || t; else raise notice '% kept: % rows', t, n; end if;
  end loop;
end $$;
notify pgrst, 'reload schema';
-- >>> END rollback body <<<
insert into dry select 'R1 rollback: the functions are gone, the empty tables too', '0 true', x, x = '0 true' from (select (select count(*) from pg_proc where proname in ('patient_allergy_state', 'patient_allergy_record', 'patient_allergy_core', 'doctor_past_notes', 'doctor_day_before_notes', 'allergy_norm')) || ' ' || (to_regclass('public.patient_allergy_records') is null)::text x) z;
insert into dry select 'R2 doctor_day is the previous one', 'same', case when md5(pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure)) = dd then 'same' else 'differs' end, md5(pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure)) = dd from was;
insert into dry select 'R3 only signed-in staff may run it', 'false true', x, x = 'false true' from (select has_function_privilege('anon', 'public.doctor_day(text,jsonb)', 'execute')::text || ' ' || has_function_privilege('authenticated', 'public.doctor_day(text,jsonb)', 'execute')::text x) z;
select step, expected, actual, case when ok then 'PASS' when ok is null and expected = 'INFO' then 'INFO' else 'FAIL' end result from dry order by case when ok then 2 when ok is null and expected = 'INFO' then 1 else 0 end, step;
rollback;
