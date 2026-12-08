-- Live dry-run of 20261208130000_assistant_patient_lookup.sql (owner report 2026-12-08 17:19: «عايز اعمل حجز باسم محمد عبدالعال عند د. دينا
-- حسني اليوم الساعة 11» → «مالقيتش ملف»). Needs 20261208120000 applied. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept
-- (the attach, the booking, the actions and the audit are rolled back). Output: ONE table — file CODES and counts only, no patient names.
-- Every call runs AS A PLAIN reception account (xr_a / xr_e pick).
--   L1 lookup «محمد عبدالعال» → the files (codes) — and how many the old plain search (search_patients_basic) finds for the same words
--   L2 «محمد عبد العال» (with the space) → exactly the same files as L1 (spaces ignored, select-search folding)
--   L3 «عبدالعال» → at least the L1 files
--   H1 hold_book on one of those ARCHIVE files (booking.archive_patient_id) + confirm (the one-tap pair) on a free slot → the file is
--      attached to the workspace (the booking screen's own «patient_attach») and the booking is «booked», confirmed by the member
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
declare bp jsonb; arch uuid; r jsonb;
begin
  if p_action = 'hold_book' and jsonb_typeof(p_payload->'booking') = 'object' and nullif(p_payload#>>'{booking,patient_id}', '') is null
     and nullif(p_payload#>>'{booking,archive_patient_id}', '') is not null then
    begin arch := (p_payload#>>'{booking,archive_patient_id}')::uuid; exception when others then raise exception 'ملف المريض غير متاح'; end;
    -- the booking screen's own step when a file is picked from the archive (same rights, idempotent per file)
    r := public.clinic_reception_command(p_workspace, 'patient_attach', jsonb_build_object('patient_id', arch), gen_random_uuid());
    bp := (p_payload->'booking') - 'archive_patient_id' || jsonb_build_object('patient_id', r->>'id');
    return clinic_reception.assistant_before_patient_lookup(p_workspace, p_action, p_payload || jsonb_build_object('booking', bp));
  end if;
  return clinic_reception.assistant_before_patient_lookup(p_workspace, p_action, p_payload);
end $$;
revoke all on function public.clinic_reception_assistant(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_assistant(uuid, text, jsonb) to authenticated;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare ws uuid; rec_uid uuid; rec_id uuid; l1 jsonb; l2 jsonb; l3 jsonb; old int; err text; arch uuid; src record; g timestamptz; mins int; r jsonb; c jsonb; appt uuid;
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

  -- H1: one-tap booking on an archive file (prefer one not attached yet)
  select (x->>'archive_patient_id')::uuid into arch from jsonb_array_elements(coalesce(l1, '[]')) x order by (x->>'id') is not null, x->>'file_no' limit 1;
  if arch is null then raise exception 'dry-run H1: L1 found no file'; end if;
  select a.provider_id, a.service_id, greatest(15, (extract(epoch from a.ends_at - a.starts_at) / 60)::int) m into src
    from clinic_reception.appointments a join clinic_reception.services s on s.id = a.service_id
   where a.workspace_id = ws and s.active and a.created_at > now() - interval '30 days'
     and exists (select 1 from clinic_reception.availability v where v.workspace_id = ws and v.provider_id = a.provider_id and v.ends_at > now() + interval '2 hours')
   order by a.created_at desc limit 1;
  if src.provider_id is null then raise exception 'dry-run H1: no recent booking of a doctor with future hours'; end if;
  mins := src.m;
  select gg into g from clinic_reception.availability v, generate_series(v.starts_at, v.ends_at - make_interval(mins => mins), interval '15 minutes') gg
   where v.workspace_id = ws and v.provider_id = src.provider_id and gg > now() + interval '1 hour'
     and not exists (select 1 from clinic_reception.appointments x where x.provider_id = src.provider_id and x.status not in ('cancelled','no_show')
                       and x.starts_at < gg + make_interval(mins => mins) and x.ends_at > gg)
     and not exists (select 1 from clinic_reception.appointments x join clinic_reception.patients p on p.id = x.patient_id where p.patient_id = arch
                       and x.status not in ('cancelled','no_show') and x.starts_at < gg + make_interval(mins => mins) and x.ends_at > gg)
   order by gg limit 1;
  if g is null then raise exception 'dry-run H1: no free slot'; end if;
  set local role authenticated;
  begin
    r := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('token', gen_random_uuid(), 'booking', jsonb_build_object('archive_patient_id', arch,
           'provider_id', src.provider_id, 'service_id', src.service_id, 'starts_at', g, 'source', 'phone', 'source_evidence', 'patient', 'same_day_ok', true, 'confirm_duplicate', true)));
    c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
  exception when others then c := null; err := sqlerrm; end;
  reset role;
  appt := (r->>'appointment_id')::uuid;
  insert into dry values ('H1 book on an archive file (one tap)', 'attached + booked, confirmed by the member',
    coalesce(c->>'state', err) || ' / ' || coalesce((select a.status || ' attached=' || (p.patient_id = arch) || ' by_member=' || (a.assistant_confirmed_by = rec_id)
      from clinic_reception.appointments a join clinic_reception.patients p on p.id = a.patient_id where a.id = appt), 'none'),
    c->>'state' = 'confirmed' and exists (select 1 from clinic_reception.appointments a join clinic_reception.patients p on p.id = a.patient_id
      where a.id = appt and a.status = 'booked' and p.patient_id = arch and p.workspace_id = ws and a.assistant_confirmed_by = rec_id));
end $t$;
select * from dry;
rollback;
