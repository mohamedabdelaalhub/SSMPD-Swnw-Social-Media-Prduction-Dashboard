-- Patient safety: one answer for «is this patient allergic to a drug?», and the doctor's notes (2026-12-24, after a check on a copy).
--   M1 the prescription form and the patient file looked for the name 'drug_allergies'; the old archive wrote «حساسية من الادوية», so a marked file read as «no allergy».
--   M3 clinic_reception.doctor_visit_notes was read for today's visit only: past notes were never shown again.
--   I5 «إنهاء الكشف» saved the note in a separate call and closed the sheet even when that call failed.
-- 1. public.patient_allergy_state(patient): the ONE state every screen shows, with its wording —
--      known      a drug (or the text as written) is recorded: by the doctor, in the file, or in the pre-examination
--      review     every box of the old file is ticked (a transfer error is likely): still a warning, never «none»
--      marked     the drug-allergy box is ticked, without a name
--      none       somebody ASKED and recorded «none» (the doctor here, or «لا يوجد» written in the pre-examination)
--      not_asked  nothing was recorded
--    The old names are mapped while reading (public.allergy_key); no old record is changed. Readers: whoever reads the medical profile today, and the doctor of today's
--    case; inside their branches; never the assistant account.
-- 2. public.patient_allergy_record(patient, 'drug' | 'none', drug, confirm): the doctor of today's case, the assigned doctor, or a doctor account with archive access records it from
--    the prescription form. New table public.patient_allergy_records: append only (nothing is edited or deleted), dated, with the author's name and what was known at that
--    moment (`seen`): the audit is the table itself. «none» over a recorded name needs a second confirmation, and never hides something written after it.
-- 3. public.doctor_day: a wrapper; the previous body becomes clinic_reception.doctor_day_before_notes, unchanged.
--      patient        + past_notes: the notes of the patient's earlier visits TO THIS DOCTOR (his own notes, as today: another doctor's note text was never readable), with their addenda
--      note_addendum  a dated addition to such a note (new table clinic_reception.doctor_visit_note_addenda); the old note itself is never edited
--      done           when it carries the note, the note is saved first, in the same transaction; a note that is refused ends nothing.
--                     keep = true (the doctor's sheet; owner 2026-12-25): when only the ENDING is refused (the service is not executed yet, a missing supply, …) what was saved stays saved, the visit
--                     stays open, nothing of the ending is kept (no event, message or audit), and the answer is {ended: false, reason, closed}. Without keep it is refused as a whole, as before.
-- Nothing removed. Rollback: supabase/rollbacks/20261224320000_allergy_notes_safety.rollback.sql (the two new tables are kept when they hold rows).
-- PGlite: tests/allergy-notes-sql.cjs   Live dry-run (rolled back): tests/allergy-notes-live-rollback.sql
begin;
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
commit;
