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
--     fails the same way; live dry-run 2026-12-08): the assistant asks the mobile once and sends it as booking.patient_phone; it is
--     written on that archive file (phone + phone_normalized, only when the file has none, only for a member with archive rights),
--     then the file is attached. Without it: «رقم موبايل المريض مطلوب» (hint phone_required).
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

create function public.clinic_reception_assistant(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare bp jsonb; arch uuid; r jsonb; ph text; d text;
begin
  if p_action = 'hold_book' and jsonb_typeof(p_payload->'booking') = 'object' and nullif(p_payload#>>'{booking,patient_id}', '') is null
     and nullif(p_payload#>>'{booking,archive_patient_id}', '') is not null then
    begin arch := (p_payload#>>'{booking,archive_patient_id}')::uuid; exception when others then raise exception 'ملف المريض غير متاح'; end;
    -- the archive file has no phone: the mobile the member typed is written on it first (attach copies it; the workspace needs one)
    select nullif(btrim(coalesce(p.phone, '')), '') into ph from public.patients p where p.id = arch and p.status = 'active';
    if not found then raise exception 'ملف المريض غير متاح'; end if;
    if ph is null then
      d := regexp_replace(translate(coalesce(p_payload#>>'{booking,patient_phone}', ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g');
      d := regexp_replace(regexp_replace(d, '^0020', '0'), '^20(?=1\d{9}$)', '0');
      if d !~ '^01[0125]\d{8}$' then raise exception 'رقم موبايل المريض مطلوب — الملف ده مالوش تليفون' using hint = 'phone_required'; end if;
      perform clinic_reception.access(p_workspace, 'book');
      if not (public.has_archive_access() or public.has_archive_review_access()) then raise exception 'لا توجد صلاحية لتعديل ملف المريض'; end if;
      update public.patients set phone = d where id = arch and nullif(btrim(coalesce(phone, '')), '') is null;
      if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'patients' and column_name = 'phone_normalized') then
        execute 'update public.patients set phone_normalized = $1 where id = $2 and phone_normalized is null' using '+2' || d, arch;
      end if;
    end if;
    -- the booking screen's own step when a file is picked from the archive (same rights, idempotent per file)
    r := public.clinic_reception_command(p_workspace, 'patient_attach', jsonb_build_object('patient_id', arch), gen_random_uuid());
    bp := (p_payload->'booking') - 'archive_patient_id' - 'patient_phone' || jsonb_build_object('patient_id', r->>'id');
    return clinic_reception.assistant_before_patient_lookup(p_workspace, p_action, p_payload || jsonb_build_object('booking', bp));
  end if;
  return clinic_reception.assistant_before_patient_lookup(p_workspace, p_action, p_payload);
end $$;
revoke all on function public.clinic_reception_assistant(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_assistant(uuid, text, jsonb) to authenticated;
