-- Live dry-run of 20261208130000_assistant_patient_lookup.sql (owner report 2026-12-08 17:19: «عايز اعمل حجز باسم محمد عبدالعال عند د. دينا
-- حسني اليوم الساعة 11» → «مالقيتش ملف»). Needs 20261208120000 applied. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept
-- (the attach, the booking, the actions and the audit are rolled back). Output: ONE table — file CODES and counts only, no patient names.
-- Every call runs AS A PLAIN reception account (xr_a / xr_e pick).
--   L1 lookup «محمد عبدالعال» → the files (codes) — and how many the old plain search (search_patients_basic) finds for the same words
--   L2 «محمد عبد العال» (with the space) → exactly the same files as L1 (spaces ignored, select-search folding)
--   L3 «عبدالعال» → at least the L1 files
--   X1 an archive file with NO phone, booked without a mobile → refused «رقم موبايل المريض مطلوب» (nothing attached)
--   H1 the same phoneless file + a test mobile (booking.patient_phone) → the mobile is on the RECEPTION's copy only
--      (clinic_reception.patients), the archive file is untouched, the audit says «phone_from assistant»; booked + confirmed (one tap)
--   H2 an archive file WITH a phone → attached and booked + confirmed (no phone sent)
--   E0 a reception copy whose phone is '' (the live H1 state, set up here) keeps a typed mobile when sync_native_links runs
--   X2 a reception copy with phone '' booked by patient_id without a mobile → refused «رقم موبايل المريض مطلوب» (it is asked)
--   H3 the same copy + a test mobile → the mobile is written on that copy (not ''), archive untouched, audit, booked + confirmed
--   H4 another phoneless archive file whose reception copy has phone '', booked by archive_patient_id + a mobile → the same
-- (A brand-new file is made by the patients-create function from the page — not SQL; covered by the Playwright test.)
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
-- «✦ مساعد الاستقبال» finds the patient in the archive like the booking screen does (owner report 2026-12-08 17:19, via main chat 7:
-- «عايز اعمل حجز باسم محمد عبدالعال عند د. دينا حسني اليوم الساعة 11» → «مالقيتش ملف للمريض ده» while public.patients has 3 files).
-- Cause: the assistant matched only the workspace's own list (clinic_reception.patients in the snapshot), never the archive
-- (public.patients) that the booking screen searches (clinic_reception_directory → search_patients_basic, a plain ILIKE).
--   * public.clinic_reception_patient_lookup(ws, term): READ-ONLY. The same gate as the booking screen's archive search
--     (clinic_reception.access(ws,'book') + live workspace + the search_patients_basic rights), but matched like select-search:
--     أ/إ/آ = ا, ة = ه, ى = ي, no diacritics, and spaces ignored («عبد العال» = «عبدالعال»); every word of the term must be in the name;
--     or the phone (digits) / the file code. Returns up to 20 files: archive id, name, code, phone, and the workspace's own patient id
--     when the file is already attached.
--   * clinic_reception_assistant('hold_book'): a booking may name the ARCHIVE file (booking.archive_patient_id) instead of the
--     workspace patient: the file is attached first by the SAME clinic_reception_command('patient_attach') the booking screen runs
--     when a file is picked from the archive (same rights), then the booking is held as before. Nothing else changes.
--     An archive file with NO phone cannot be attached (clinic_reception.patients.phone is NOT NULL — the booking screen's attach
--     fails the same way; live dry-run 2026-12-08): the assistant asks the mobile once and sends it as booking.patient_phone. It is
--     written ONLY on the reception's copy (clinic_reception.patients.phone) — the archive file is NOT touched (main chat 7: reception
--     has no right to edit archive files). The attach is the same as «patient_attach» (same checks: 'book', live workspace, the attach
--     rights, an active file) with that mobile, and the audit row says the mobile came from the assistant.
--     Without it: «رقم موبايل المريض مطلوب» (hint phone_required), nothing attached.
--     The same for a file already on the reception list whose phone is '' (NOT NULL but empty — live dry-run 2026-12-08, H1): an empty
--     phone counts as no phone on the archive file AND on the reception's copy (nullif(btrim(phone), '')); the assistant asks the mobile
--     and it is written on that copy (booking.patient_id + booking.patient_phone, gate 'book' — the same gate as «تعديل بيانات المريض»
--     for the reception file; the archive file is not touched), with an audit row.
--   * clinic_reception.patients: a typed mobile is no longer wiped. clinic_reception.sync_native_links (runs on every hold/confirm)
--     copies coalesce(archive.phone, '') onto every reception copy, so a phoneless archive file blanked the mobile the member had just
--     typed (that is why H1 read reception_phone=''). A BEFORE UPDATE trigger keeps the copy's phone when the new value is empty/null
--     and the old one is not. A real phone still replaces it; nothing else changes.
-- A new patient (no file at all) is created by the booking screen's own path (the patients-create function, from the page) before
-- «نفّذ» holds the booking with that new archive id — no new write path here.
-- Rename-wrap: the previous body is kept as clinic_reception.assistant_before_patient_lookup (revoked). Nothing removed.
-- Rollback: supabase/rollbacks/20261208130000_assistant_patient_lookup.rollback.sql
-- Live dry-run (rolled back): tests/assistant-patient-lookup-live-rollback.sql
do $$ begin
  if to_regprocedure('clinic_reception.assistant_before_refund(uuid,text,jsonb)') is null then raise exception 'طبّق 20261208120000 الأول'; end if;
  if to_regprocedure('public.clinic_reception_directory(uuid,text)') is null then raise exception 'بحث الأرشيف (clinic_reception_directory) مش موجود'; end if;
  if to_regprocedure('clinic_reception.assistant_before_patient_lookup(uuid,text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the select-search fold, in SQL: one key per name (no spaces, no diacritics, one alef / ha / ya)
create function clinic_reception.name_key(p text) returns text language sql immutable parallel safe set search_path = pg_catalog as $$
  select lower(regexp_replace(translate(coalesce(p, ''), 'أإآٱىةـ٠١٢٣٤٥٦٧٨٩', 'اااايه0123456789'), '[ً-ٰٟ[:space:]]', '', 'g'))
$$;

create function public.clinic_reception_patient_lookup(p_workspace uuid, p_term text) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare t text := btrim(coalesce(p_term, '')); words text[]; d text;
begin
  perform clinic_reception.access(p_workspace, 'book');
  if not exists (select 1 from clinic_reception.workspaces where id = p_workspace and mode = 'live') then
    raise exception 'البحث في الأرشيف الفعلي غير متاح بمساحة التجربة'; end if;
  -- the same rights as the booking screen's archive search (public.search_patients_basic)
  if public.is_controlled_finance() and not public.finance_module_allowed('contracting_entities', 'create') then raise exception 'ليس لديك صلاحية البحث لربط مريض'; end if;
  if not (public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
          or public.has_role('nursing') or public.can_manage_contracting_entities()) then
    raise exception 'not allowed'; end if;
  if length(t) < 2 or length(t) > 100 then raise exception 'أدخل حرفين على الأقل أو رقم الملف'; end if;
  select array_agg(clinic_reception.name_key(x)) into words from regexp_split_to_table(t, '\s+') x where clinic_reception.name_key(x) <> '';
  d := regexp_replace(translate(t, '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g');
  return (select coalesce(jsonb_agg(r order by r->>'name'), '[]'::jsonb) from (
    select jsonb_build_object('archive_patient_id', p.id, 'name', p.full_name, 'file_no', p.patient_code, 'phone', p.phone,
             'id', (select rp.id from clinic_reception.patients rp where rp.workspace_id = p_workspace and rp.patient_id = p.id)) r
      from public.patients p
     where p.status = 'active'
       and ((words is not null and (select bool_and(strpos(clinic_reception.name_key(p.full_name), w) > 0) from unnest(words) w))
            or (length(d) >= 7 and regexp_replace(coalesce(p.phone, ''), '\D', '', 'g') like '%' || right(d, 10) || '%')
            or lower(coalesce(p.patient_code, '')) = lower(t))
     order by p.full_name limit 20) x);
end $$;
revoke all on function public.clinic_reception_patient_lookup(uuid, text) from public, anon;
grant execute on function public.clinic_reception_patient_lookup(uuid, text) to authenticated;

alter function public.clinic_reception_assistant(uuid, text, jsonb) rename to assistant_before_patient_lookup;
alter function public.assistant_before_patient_lookup(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.assistant_before_patient_lookup(uuid, text, jsonb) from public, anon, authenticated;

-- an empty phone never replaces a phone the reception copy already has (sync_native_links copies coalesce(archive.phone, ''))
create function clinic_reception.keep_reception_phone() returns trigger language plpgsql set search_path = pg_catalog as $$
begin
  if nullif(btrim(coalesce(new.phone, '')), '') is null and nullif(btrim(coalesce(old.phone, '')), '') is not null then new.phone := old.phone; end if;
  return new;
end $$;
revoke all on function clinic_reception.keep_reception_phone() from public, anon, authenticated;
create trigger keep_reception_phone before update of phone on clinic_reception.patients
  for each row execute function clinic_reception.keep_reception_phone();

-- the mobile the member typed for a file with no phone (the archive's, or '' on the reception copy): digits, an Egyptian mobile, or null
create function clinic_reception.typed_mobile(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select case when x ~ '^01[0125]\d{8}$' then x end
    from (select regexp_replace(regexp_replace(regexp_replace(translate(coalesce(p, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g'), '^0020', '0'), '^20(?=1\d{9}$)', '0') x) t
$$;
revoke all on function clinic_reception.typed_mobile(text) from public, anon, authenticated;

create function public.clinic_reception_assistant(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare bp jsonb; arch uuid; pid uuid; r jsonb; d text; me uuid; rid uuid; cur text; person public.patients%rowtype;
begin
  if p_action = 'hold_book' and jsonb_typeof(p_payload->'booking') = 'object' and nullif(p_payload#>>'{booking,patient_id}', '') is null
     and nullif(p_payload#>>'{booking,archive_patient_id}', '') is not null then
    begin arch := (p_payload#>>'{booking,archive_patient_id}')::uuid; exception when others then raise exception 'ملف المريض غير متاح'; end;
    select * into person from public.patients p where p.id = arch and p.status = 'active';
    if not found then raise exception 'ملف المريض غير متاح'; end if;
    select rp.id, rp.phone into rid, cur from clinic_reception.patients rp where rp.workspace_id = p_workspace and rp.patient_id = arch;
    if nullif(btrim(coalesce(person.phone, '')), '') is null and nullif(btrim(coalesce(cur, '')), '') is not null then
      -- the archive file has no phone but the reception copy already has one: book on that copy as it is
      perform clinic_reception.access(p_workspace, 'book');
      r := jsonb_build_object('id', rid);
    elsif nullif(btrim(coalesce(person.phone, '')), '') is null then
      -- no phone on the archive file nor on the reception copy: the copy gets the mobile the member typed; the archive file stays as it is
      d := clinic_reception.typed_mobile(p_payload#>>'{booking,patient_phone}');
      if d is null then raise exception 'رقم موبايل المريض مطلوب — الملف ده مالوش تليفون' using hint = 'phone_required'; end if;
      -- the checks of «patient_attach» (20261017044739), then the same row with the typed mobile
      me := clinic_reception.access(p_workspace, 'book');
      if not exists (select 1 from clinic_reception.workspaces where id = p_workspace and mode = 'live') then raise exception 'لا تنقل بيانات مرضى حقيقية إلى مساحة التجربة'; end if;
      if not (public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads() or public.has_role('nursing')) then
        raise exception 'لا توجد صلاحية لربط ملف المريض'; end if;
      insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, gender, created_by)
        values (p_workspace, person.id, person.patient_code, person.full_name, d, person.gender, me)
        on conflict (workspace_id, patient_id) do update set file_no = excluded.file_no, name = excluded.name, phone = excluded.phone, gender = excluded.gender
        returning id into rid;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'patient_attach', rid, jsonb_build_object('archive_patient_id', person.id, 'phone_from', 'assistant',
                'note', 'الموبايل اتكتب من مساعد الاستقبال — ملف الأرشيف مالوش تليفون (الأرشيف ما اتعدّلش)'));
      r := jsonb_build_object('id', rid);
    else
      -- the booking screen's own step when a file is picked from the archive (same rights, idempotent per file)
      r := public.clinic_reception_command(p_workspace, 'patient_attach', jsonb_build_object('patient_id', arch), gen_random_uuid());
    end if;
    bp := (p_payload->'booking') - 'archive_patient_id' - 'patient_phone' || jsonb_build_object('patient_id', r->>'id');
    return clinic_reception.assistant_before_patient_lookup(p_workspace, p_action, p_payload || jsonb_build_object('booking', bp));
  end if;
  if p_action = 'hold_book' and jsonb_typeof(p_payload->'booking') = 'object' and nullif(p_payload#>>'{booking,patient_id}', '') is not null then
    begin pid := (p_payload#>>'{booking,patient_id}')::uuid; exception when others then pid := null; end;
    select rp.phone into cur from clinic_reception.patients rp where rp.id = pid and rp.workspace_id = p_workspace;
    if found and nullif(btrim(coalesce(cur, '')), '') is null then
      -- a file on the reception list whose phone is '': the mobile the member typed goes on that copy (gate 'book', like «تعديل بيانات
      -- المريض» for the reception file); the archive file is not touched
      d := clinic_reception.typed_mobile(p_payload#>>'{booking,patient_phone}');
      if d is null then raise exception 'رقم موبايل المريض مطلوب — الملف ده مالوش تليفون' using hint = 'phone_required'; end if;
      me := clinic_reception.access(p_workspace, 'book');
      update clinic_reception.patients set phone = d where id = pid;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'patient_phone', pid, jsonb_build_object('phone_from', 'assistant', 'before', coalesce(cur, ''),
                'note', 'الموبايل اتكتب من مساعد الاستقبال — نسخة الاستقبال كانت من غير تليفون (الأرشيف ما اتعدّلش)'));
    end if;
    return clinic_reception.assistant_before_patient_lookup(p_workspace, p_action,
      p_payload || jsonb_build_object('booking', (p_payload->'booking') - 'patient_phone'));
  end if;
  return clinic_reception.assistant_before_patient_lookup(p_workspace, p_action, p_payload);
end $$;
revoke all on function public.clinic_reception_assistant(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_assistant(uuid, text, jsonb) to authenticated;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare ws uuid; rec_uid uuid; rec_id uuid; l1 jsonb; l2 jsonb; l3 jsonb; old int; err text; src record; g timestamptz; g2 timestamptz; slots timestamptz[]; mins int; r jsonb; c jsonb; appt uuid;
  nophone uuid; withphone uuid; bk jsonb; e2 uuid; e3 uuid; c2 uuid; c3 uuid; g3 timestamptz; g4 timestamptz;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id, xr_a.id into rec_uid, rec_id from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if ws is null or rec_uid is null then raise exception 'dry-run: no live workspace or plain reception account'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);

  set local role authenticated;
  begin l1 := public.clinic_reception_patient_lookup(ws, 'محمد عبدالعال'); err := null; exception when others then l1 := null; err := sqlerrm; end;
  begin select count(*) into old from public.search_patients_basic('محمد عبدالعال'); exception when others then old := -1; end;
  begin l2 := public.clinic_reception_patient_lookup(ws, 'محمد عبد العال'); exception when others then l2 := null; end;
  begin l3 := public.clinic_reception_patient_lookup(ws, 'عبدالعال'); exception when others then l3 := null; end;
  reset role;
  insert into dry values ('L1 lookup «محمد عبدالعال»', 'the files (≥ 1)', coalesce(err, jsonb_array_length(l1) || ' files: ' || (select string_agg(x->>'file_no', ', ' order by x->>'file_no') from jsonb_array_elements(l1) x)
      || ' — old plain search: ' || old), l1 is not null and jsonb_array_length(l1) >= 1);
  insert into dry values ('L2 «محمد عبد العال» (space)', 'the same files as L1',
    coalesce((select string_agg(x->>'file_no', ', ' order by x->>'file_no') from jsonb_array_elements(l2) x), 'none'),
    l2 is not null and (select array_agg(x->>'archive_patient_id' order by x->>'archive_patient_id') from jsonb_array_elements(l1) x)
                     = (select array_agg(x->>'archive_patient_id' order by x->>'archive_patient_id') from jsonb_array_elements(l2) x));
  insert into dry values ('L3 «عبدالعال»', 'at least the L1 files', coalesce(jsonb_array_length(l3) || ' files', 'none'),
    l3 is not null and not exists (select 1 from jsonb_array_elements(l1) a where not exists (select 1 from jsonb_array_elements(l3) b where b->>'archive_patient_id' = a->>'archive_patient_id')));

  -- the doctor + service the reception booked recently, and two free slots of that doctor
  select a.provider_id, a.service_id, greatest(15, (extract(epoch from a.ends_at - a.starts_at) / 60)::int) m into src
    from clinic_reception.appointments a join clinic_reception.services s on s.id = a.service_id
   where a.workspace_id = ws and s.active and a.created_at > now() - interval '30 days'
     and exists (select 1 from clinic_reception.availability v where v.workspace_id = ws and v.provider_id = a.provider_id and v.ends_at > now() + interval '2 hours')
   order by a.created_at desc limit 1;
  if src.provider_id is null then raise exception 'dry-run H: no recent booking of a doctor with future hours'; end if;
  mins := src.m;
  select array_agg(gg order by gg) into slots from (select gg from clinic_reception.availability v, generate_series(v.starts_at, v.ends_at - make_interval(mins => mins), interval '15 minutes') gg
   where v.workspace_id = ws and v.provider_id = src.provider_id and gg > now() + interval '1 hour'
     and not exists (select 1 from clinic_reception.appointments x where x.provider_id = src.provider_id and x.status not in ('cancelled','no_show')
                       and x.starts_at < gg + make_interval(mins => mins) and x.ends_at > gg)
   order by gg limit 40) z;
  if coalesce(array_length(slots, 1), 0) < 2 then raise exception 'dry-run H: fewer than 2 free slots'; end if;
  g := slots[1]; g2 := (select x from unnest(slots) x where x >= slots[1] + make_interval(mins => mins) order by x limit 1);
  if g2 is null then raise exception 'dry-run H: no second free slot'; end if;
  g3 := (select x from unnest(slots) x where x >= g2 + make_interval(mins => mins) order by x limit 1);
  g4 := (select x from unnest(slots) x where x >= g3 + make_interval(mins => mins) order by x limit 1);
  if g4 is null then raise exception 'dry-run H: fewer than 4 free slots'; end if;
  -- a phoneless archive file not in the workspace yet (prefer one of L1), and one WITH a phone
  select p.id into nophone from public.patients p where p.status = 'active' and nullif(btrim(coalesce(p.phone, '')), '') is null
     and not exists (select 1 from clinic_reception.patients rp where rp.workspace_id = ws and rp.patient_id = p.id)
   order by (p.id::text in (select x->>'archive_patient_id' from jsonb_array_elements(coalesce(l1, '[]')) x)) desc, p.id limit 1;
  select p.id into withphone from public.patients p where p.status = 'active' and nullif(btrim(coalesce(p.phone, '')), '') is not null
     and not exists (select 1 from clinic_reception.patients rp where rp.workspace_id = ws and rp.patient_id = p.id)
     and not exists (select 1 from public.patients q where q.id <> p.id and q.status = 'active' and q.phone = p.phone)
   order by (p.id::text in (select x->>'archive_patient_id' from jsonb_array_elements(coalesce(l1, '[]')) x)) desc, p.id limit 1;
  if nophone is null or withphone is null then raise exception 'dry-run H: no phoneless (%) or phone (%) archive file outside the workspace', nophone, withphone; end if;
  -- two more phoneless archive files (prefer ones already on the reception list); their reception copies are set to phone '' here
  -- (the state the live H1 showed) with the new keep-phone trigger off — rolled back with everything else
  select p.id into e2 from public.patients p where p.status = 'active' and nullif(btrim(coalesce(p.phone, '')), '') is null and p.id <> nophone
   order by exists (select 1 from clinic_reception.patients rp where rp.workspace_id = ws and rp.patient_id = p.id) desc, p.id limit 1;
  select p.id into e3 from public.patients p where p.status = 'active' and nullif(btrim(coalesce(p.phone, '')), '') is null and p.id not in (nophone, e2)
   order by exists (select 1 from clinic_reception.patients rp where rp.workspace_id = ws and rp.patient_id = p.id) desc, p.id limit 1;
  if e2 is null or e3 is null then raise exception 'dry-run E: fewer than 3 phoneless archive files'; end if;
  alter table clinic_reception.patients disable trigger keep_reception_phone;
  insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, gender, created_by)
    select ws, p.id, p.patient_code, p.full_name, '', p.gender, rec_id from public.patients p where p.id in (e2, e3)
    on conflict (workspace_id, patient_id) do update set phone = '';
  alter table clinic_reception.patients enable trigger keep_reception_phone;
  select id into c2 from clinic_reception.patients where workspace_id = ws and patient_id = e2;
  select id into c3 from clinic_reception.patients where workspace_id = ws and patient_id = e3;
  -- E0 the sync that runs on every hold/confirm no longer blanks a typed mobile
  update clinic_reception.patients set phone = '01099999993' where id = c3;
  perform clinic_reception.sync_native_links(ws);
  insert into dry values ('E0 sync keeps a typed mobile (archive phoneless)', 'reception copy still 01099999993 after sync_native_links',
    coalesce((select phone from clinic_reception.patients where id = c3), 'none'), (select phone from clinic_reception.patients where id = c3) = '01099999993');
  alter table clinic_reception.patients disable trigger keep_reception_phone;
  update clinic_reception.patients set phone = '' where id = c3;
  alter table clinic_reception.patients enable trigger keep_reception_phone;
  bk := jsonb_build_object('provider_id', src.provider_id, 'service_id', src.service_id, 'source', 'phone', 'source_evidence', 'patient', 'same_day_ok', true, 'confirm_duplicate', true);

  -- X1 phoneless without a mobile → refused, nothing attached
  set local role authenticated;
  begin r := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('token', gen_random_uuid(), 'booking', bk || jsonb_build_object('archive_patient_id', nophone, 'starts_at', g))); err := 'accepted';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('X1 phoneless file, no mobile', 'refused «رقم موبايل المريض مطلوب», not attached', err || ' / attached=' || exists (select 1 from clinic_reception.patients where workspace_id = ws and patient_id = nophone),
    err like 'رقم موبايل المريض مطلوب%' and not exists (select 1 from clinic_reception.patients where workspace_id = ws and patient_id = nophone));

  -- H1 the same file + a test mobile → on the reception copy only, archive untouched, booked (one tap)
  set local role authenticated;
  begin
    r := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('token', gen_random_uuid(), 'booking', bk || jsonb_build_object('archive_patient_id', nophone, 'patient_phone', '01099999990', 'starts_at', g)));
    c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
  exception when others then c := null; err := sqlerrm; end;
  reset role;
  appt := (r->>'appointment_id')::uuid;
  insert into dry values ('H1 phoneless file + mobile (one tap)', 'mobile on the reception copy only, archive untouched, audit, booked by the member',
    coalesce(c->>'state', err) || ' / archive_phone=' || coalesce(nullif(btrim(coalesce((select phone from public.patients where id = nophone), '')), ''), 'empty')
      || ' / reception_phone=' || coalesce((select phone from clinic_reception.patients where workspace_id = ws and patient_id = nophone), 'none')
      || ' / audit=' || exists (select 1 from clinic_reception.audit where workspace_id = ws and action = 'patient_attach' and detail->>'phone_from' = 'assistant' and detail->>'archive_patient_id' = nophone::text)
      || ' / ' || coalesce((select a.status || ' by_member=' || (a.assistant_confirmed_by = rec_id) from clinic_reception.appointments a where a.id = appt), 'none'),
    c->>'state' = 'confirmed'
      and nullif(btrim(coalesce((select phone from public.patients where id = nophone), '')), '') is null
      and (select phone from clinic_reception.patients where workspace_id = ws and patient_id = nophone) = '01099999990'
      and exists (select 1 from clinic_reception.audit where workspace_id = ws and action = 'patient_attach' and detail->>'phone_from' = 'assistant' and detail->>'archive_patient_id' = nophone::text)
      and exists (select 1 from clinic_reception.appointments a join clinic_reception.patients p on p.id = a.patient_id
                   where a.id = appt and a.status = 'booked' and p.patient_id = nophone and p.workspace_id = ws and a.assistant_confirmed_by = rec_id));

  -- H2 a file with a phone → attached, booked (no phone sent)
  set local role authenticated;
  begin
    r := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('token', gen_random_uuid(), 'booking', bk || jsonb_build_object('archive_patient_id', withphone, 'starts_at', g2)));
    c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
  exception when others then c := null; err := sqlerrm; end;
  reset role;
  appt := (r->>'appointment_id')::uuid;
  insert into dry values ('H2 file with a phone (one tap)', 'attached, booked by the member',
    coalesce(c->>'state', err) || ' / ' || coalesce((select a.status || ' attached=' || (p.patient_id = withphone) from clinic_reception.appointments a join clinic_reception.patients p on p.id = a.patient_id where a.id = appt), 'none'),
    c->>'state' = 'confirmed' and exists (select 1 from clinic_reception.appointments a join clinic_reception.patients p on p.id = a.patient_id
      where a.id = appt and a.status = 'booked' and p.patient_id = withphone and a.assistant_confirmed_by = rec_id));

  -- X2 a reception copy with phone '' booked by its own id, no mobile → asked (refused), the copy stays ''
  set local role authenticated;
  begin r := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('token', gen_random_uuid(), 'booking', bk || jsonb_build_object('patient_id', c2, 'starts_at', g3))); err := 'accepted';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('X2 reception copy with phone '''', no mobile', 'refused «رقم موبايل المريض مطلوب»', err || ' / reception_phone=' || coalesce((select phone from clinic_reception.patients where id = c2), 'none'),
    err like 'رقم موبايل المريض مطلوب%' and (select phone from clinic_reception.patients where id = c2) = '');

  -- H3 the same copy + a test mobile → written on that copy, archive untouched, audit, booked (one tap)
  set local role authenticated;
  begin
    r := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('token', gen_random_uuid(), 'booking', bk || jsonb_build_object('patient_id', c2, 'patient_phone', '01099999991', 'starts_at', g3)));
    c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
  exception when others then c := null; err := sqlerrm; end;
  reset role;
  appt := (r->>'appointment_id')::uuid;
  insert into dry values ('H3 reception copy '''' + mobile (one tap)', 'mobile on that copy, archive untouched, audit, booked by the member',
    coalesce(c->>'state', err) || ' / archive_phone=' || coalesce(nullif(btrim(coalesce((select phone from public.patients where id = e2), '')), ''), 'empty')
      || ' / reception_phone=' || coalesce((select phone from clinic_reception.patients where id = c2), 'none')
      || ' / audit=' || exists (select 1 from clinic_reception.audit where workspace_id = ws and action = 'patient_phone' and entity_id = c2 and detail->>'phone_from' = 'assistant')
      || ' / ' || coalesce((select a.status || ' by_member=' || (a.assistant_confirmed_by = rec_id) from clinic_reception.appointments a where a.id = appt), 'none'),
    c->>'state' = 'confirmed'
      and nullif(btrim(coalesce((select phone from public.patients where id = e2), '')), '') is null
      and (select phone from clinic_reception.patients where id = c2) = '01099999991'
      and exists (select 1 from clinic_reception.audit where workspace_id = ws and action = 'patient_phone' and entity_id = c2 and detail->>'phone_from' = 'assistant')
      and exists (select 1 from clinic_reception.appointments a where a.id = appt and a.status = 'booked' and a.patient_id = c2 and a.assistant_confirmed_by = rec_id));

  -- H4 a phoneless archive file whose reception copy has phone '', booked by archive_patient_id + a mobile → the same
  set local role authenticated;
  begin
    r := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('token', gen_random_uuid(), 'booking', bk || jsonb_build_object('archive_patient_id', e3, 'patient_phone', '01099999992', 'starts_at', g4)));
    c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
  exception when others then c := null; err := sqlerrm; end;
  reset role;
  appt := (r->>'appointment_id')::uuid;
  insert into dry values ('H4 archive file, copy '''' + mobile (one tap)', 'mobile on that copy, archive untouched, booked by the member',
    coalesce(c->>'state', err) || ' / archive_phone=' || coalesce(nullif(btrim(coalesce((select phone from public.patients where id = e3), '')), ''), 'empty')
      || ' / reception_phone=' || coalesce((select phone from clinic_reception.patients where id = c3), 'none')
      || ' / ' || coalesce((select a.status || ' same_copy=' || (a.patient_id = c3) from clinic_reception.appointments a where a.id = appt), 'none'),
    c->>'state' = 'confirmed'
      and nullif(btrim(coalesce((select phone from public.patients where id = e3), '')), '') is null
      and (select phone from clinic_reception.patients where id = c3) = '01099999992'
      and exists (select 1 from clinic_reception.appointments a where a.id = appt and a.status = 'booked' and a.patient_id = c3 and a.assistant_confirmed_by = rec_id));
end $t$;
select * from dry;
rollback;
