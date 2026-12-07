-- HR «حضور بالموبايل» + selfie and a photo archive (owner 2026-12-07, relayed by the main chat): a front-camera selfie is
-- taken at punch time and is REQUIRED for the punch to be accepted; no second approval — the punch still records in / out at
-- once exactly like before (every check of 20261206600000 unchanged). HR / general manager / super admin (clinic_people.manage())
-- get an archive of every phone attempt (accepted and refused) with the photos; the employee sees only his own («سجلي»).
--
-- * Photos: private Storage bucket «hr-phone-selfies» (public = false, 600 KB, jpeg / webp only), path
--   <person_id>/<yyyy-mm-dd>/<uuid>.jpg. INSERT: only the switched-on employee, into his own folder. SELECT: the folder's owner and
--   HR (manage()). No UPDATE / DELETE policy for anyone (append-only). The browser reads a photo only through a short signed URL;
--   the RPC returns paths, never URLs.
-- * Punch: the browser uploads the selfie first, then calls 'punch' with selfie_path. The server checks the object exists in
--   storage.objects for this bucket, in the caller's own folder, created in the last 5 minutes and never used before (unique
--   index). No / bad selfie → refused («لازم صورة سيلفي وقت التسجيل»), logged in phone_att_log like every refusal, no punch.
--   With a valid selfie the previous function runs unchanged (it records or refuses as before) and the selfie_path is stored on
--   its log row — accepted or refused. A person not switched on gets the previous answer («مش متفعّل») first.
-- * public.hr_phone_attendance(p_action, p_payload) is wrapped: the previous function is kept as
--   clinic_people.hr_phone_attendance_before_selfie (revoked from callers) and every other action goes to it unchanged.
--   New: 'status' also returns person_id + selfie_required; 'archive' {from, to, person_id?, q?, result all|ok|refused, limit,
--   offset} for manage(); 'my_archive' {from, to, limit, offset} for the employee (own rows only).
-- Rollback: supabase/rollbacks/20261207450000_hr_phone_selfie.rollback.sql (the previous function comes back as it was).
begin;
do $g$ begin
  if to_regprocedure('public.hr_phone_attendance(text,jsonb)') is null or to_regclass('clinic_people.phone_att_log') is null then
    raise exception 'طبّق 20261206600000 (الحضور بالموبايل) الأول'; end if;
  if to_regprocedure('clinic_people.hr_phone_attendance_before_selfie(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('storage.buckets') is null or to_regclass('storage.objects') is null then raise exception 'Storage مش موجود على السيرفر'; end if;
end $g$;

alter table clinic_people.phone_att_log add column selfie_path text check (selfie_path is null or length(selfie_path) between 10 and 200);
create unique index phone_att_log_selfie_once on clinic_people.phone_att_log(selfie_path) where selfie_path is not null;
create index phone_att_log_at on clinic_people.phone_att_log(at desc);

-- the private bucket
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('hr-phone-selfies', 'hr-phone-selfies', false, 614400, array['image/jpeg', 'image/webp']::text[])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- who may write / read a selfie path: <person_id>/<yyyy-mm-dd>/<uuid>.jpg|webp
create function public.hr_phone_selfie_allowed(p_name text, p_write boolean) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(p_name, '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9]{4}-[0-9]{2}-[0-9]{2}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|webp)$'
    and public.my_admin_id() is not null
    and case when p_write then
          exists (select 1 from clinic_people.people sp join clinic_people.phone_att_people sx on sx.person_id = sp.id
                   where sp.id::text = split_part(p_name, '/', 1) and sp.admin_id = public.my_admin_id() and sx.enabled)
        else
          exists (select 1 from clinic_people.people sp where sp.id::text = split_part(p_name, '/', 1) and sp.admin_id = public.my_admin_id())
          or clinic_people.manage()
        end
$$;
revoke all on function public.hr_phone_selfie_allowed(text, boolean) from public, anon;
grant execute on function public.hr_phone_selfie_allowed(text, boolean) to authenticated;

drop policy if exists hr_phone_selfies_insert on storage.objects;
create policy hr_phone_selfies_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'hr-phone-selfies' and public.hr_phone_selfie_allowed(name, true));
drop policy if exists hr_phone_selfies_select on storage.objects;
create policy hr_phone_selfies_select on storage.objects for select to authenticated
  using (bucket_id = 'hr-phone-selfies' and public.hr_phone_selfie_allowed(name, false));
-- deliberately NO update / delete policy: a selfie is never replaced or removed from the browser

-- Arabic folding for the archive search (أ/إ/آ→ا، ة→ه، ى→ي، no tashkeel, Arabic digits → 0-9), like the screen's fold()
create function clinic_people.phone_att_fold(t text) returns text
language sql immutable set search_path = pg_catalog as $$
  select btrim(regexp_replace(translate(lower(regexp_replace(coalesce(t, ''), '[ً-ٰـ%_\\]', '', 'g')),
                                        'أإآةى٠١٢٣٤٥٦٧٨٩', 'اااهي0123456789'), '\s+', ' ', 'g'))
$$;
revoke all on function clinic_people.phone_att_fold(text) from public, anon, authenticated;

-- the previous RPC is kept as it was, under a saved name nobody can call directly
alter function public.hr_phone_attendance(text, jsonb) rename to hr_phone_attendance_before_selfie;
alter function public.hr_phone_attendance_before_selfie(text, jsonb) set schema clinic_people;
revoke all on function clinic_people.hr_phone_attendance_before_selfie(text, jsonb) from public, anon, authenticated;

create function public.hr_phone_attendance(p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); per clinic_people.people%rowtype; v jsonb; v_path text; v_kind text; v_reason text; v_key text;
        v_last bigint; v_from date; v_to date; v_lim int; v_off int; v_q text; v_pid uuid; v_res text; v_mine boolean; v_n int;
        today date := (now() at time zone 'Africa/Cairo')::date;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);

  if p_action = 'status' then
    v := clinic_people.hr_phone_attendance_before_selfie(p_action, p_payload);
    if coalesce((v->>'enabled')::boolean, false) then
      select * into per from clinic_people.people where admin_id = me;
      v := v || jsonb_build_object('selfie_required', true, 'person_id', per.id);
    end if;
    return v;

  elsif p_action = 'punch' then
    if me is null then raise exception 'سجّل دخولك الأول' using errcode = '42501'; end if;
    v_kind := p_payload->>'kind';
    select * into per from clinic_people.people where admin_id = me;
    -- bad kind / no employee file / not switched on: the previous function answers exactly as before
    if v_kind is null or v_kind not in ('in', 'out') or per.id is null
       or not exists (select 1 from clinic_people.phone_att_people ap where ap.person_id = per.id and ap.enabled) then
      return clinic_people.hr_phone_attendance_before_selfie(p_action, p_payload);
    end if;
    perform pg_advisory_xact_lock(hashtext('hr_phone_selfie:' || per.id::text));
    v_path := nullif(btrim(coalesce(p_payload->>'selfie_path', '')), '');
    v_reason := case
      when v_path is null then 'لازم صورة سيلفي وقت التسجيل — اسمح للمتصفح يستخدم الكاميرا وجرّب تاني'
      when split_part(v_path, '/', 1) <> per.id::text or not public.hr_phone_selfie_allowed(v_path, false) then 'صورة السيلفي مش في ملفك — صوّر تاني من الصفحة'
      when exists (select 1 from clinic_people.phone_att_log ul where ul.selfie_path = v_path) then 'صورة السيلفي دي اتستخدمت قبل كده — صوّر صورة جديدة'
      when not exists (select 1 from storage.objects so where so.bucket_id = 'hr-phone-selfies' and so.name = v_path
                        and so.created_at > now() - interval '5 minutes') then 'صورة السيلفي مش واصلة أو قديمة — صوّر تاني'
    end;
    if v_reason is not null then
      v_key := btrim(coalesce(p_payload->>'device_key', ''));
      insert into clinic_people.phone_att_log(person_id, admin_id, kind, ok, reason, lat, lng, accuracy_m, ip, device_hash)
      values (per.id, me, v_kind, false, v_reason, round(nullif(p_payload->>'lat', '')::numeric, 6), round(nullif(p_payload->>'lng', '')::numeric, 6),
              nullif(p_payload->>'accuracy', '')::numeric, clinic_people.client_ip(),
              case when length(v_key) >= 16 then md5('swnw-phone-att:' || v_key) end);
      return jsonb_build_object('ok', false, 'reason', v_reason, 'kind', v_kind, 'at', now(), 'selfie_ok', false);
    end if;
    select coalesce(max(id), 0) into v_last from clinic_people.phone_att_log where person_id = per.id;
    v := clinic_people.hr_phone_attendance_before_selfie(p_action, p_payload);
    update clinic_people.phone_att_log set selfie_path = v_path where person_id = per.id and id > v_last and selfie_path is null;
    get diagnostics v_n = row_count;
    if v_n <> 1 then raise exception 'تعذر حفظ صورة السيلفي مع التسجيل — جرّب تاني'; end if;
    return v || jsonb_build_object('selfie_ok', true, 'selfie_path', v_path);

  elsif p_action in ('archive', 'my_archive') then
    if me is null then raise exception 'سجّل دخولك الأول' using errcode = '42501'; end if;
    v_mine := p_action = 'my_archive';
    if v_mine then
      select * into per from clinic_people.people where admin_id = me;
      if per.id is null then raise exception 'حسابك مش مربوط بملف موظف'; end if;
    elsif not clinic_people.manage() then
      raise exception 'أرشيف الحضور بالموبايل للموارد البشرية والمدير العام' using errcode = '42501';
    end if;
    v_to := coalesce(nullif(p_payload->>'to', '')::date, today);
    v_from := coalesce(nullif(p_payload->>'from', '')::date, v_to - 6);
    if v_from > v_to then raise exception 'تاريخ البداية بعد تاريخ النهاية'; end if;
    if v_to - v_from > 366 then raise exception 'أقصى مدة سنة — صغّر الفترة'; end if;
    v_lim := least(greatest(coalesce(nullif(p_payload->>'limit', '')::int, 50), 1), 200);
    v_off := greatest(coalesce(nullif(p_payload->>'offset', '')::int, 0), 0);
    v_pid := case when v_mine then per.id else nullif(p_payload->>'person_id', '')::uuid end;
    v_q := case when v_mine then '' else clinic_people.phone_att_fold(p_payload->>'q') end;
    v_res := coalesce(nullif(p_payload->>'result', ''), 'all');
    if v_res not in ('all', 'ok', 'refused') then raise exception 'فلتر النتيجة مش معروف'; end if;
    with f as (
      select l.id, l.at, l.kind, l.ok, l.reason, l.person_id, l.distance_m, l.accuracy_m, l.selfie_path, ap.full_name, ap.code, ap.department
        from clinic_people.phone_att_log l left join clinic_people.people ap on ap.id = l.person_id
       where (l.at at time zone 'Africa/Cairo')::date between v_from and v_to
         and (v_pid is null or l.person_id = v_pid)
         and (v_res = 'all' or l.ok = (v_res = 'ok'))
         and (v_q = '' or not exists (select 1 from unnest(string_to_array(v_q, ' ')) qw(w)
                                       where qw.w <> '' and position(qw.w in clinic_people.phone_att_fold(coalesce(ap.full_name, '') || ' ' || coalesce(ap.code, ''))) = 0)))
    select jsonb_build_object('from', v_from, 'to', v_to, 'limit', v_lim, 'offset', v_off, 'mine', v_mine,
      'total', (select count(*) from f),
      'rows', coalesce((select jsonb_agg(jsonb_build_object('id', fx.id, 'at', fx.at, 'kind', fx.kind, 'ok', fx.ok, 'reason', fx.reason,
                 'person_id', fx.person_id, 'name', fx.full_name, 'code', fx.code, 'department', fx.department, 'distance_m', fx.distance_m,
                 'accuracy_m', fx.accuracy_m, 'selfie_path', fx.selfie_path) order by fx.at desc, fx.id desc)
               from (select * from f order by f.at desc, f.id desc limit v_lim offset v_off) fx), '[]'::jsonb),
      'people', case when v_mine then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('person_id', pp2.id, 'name', pp2.full_name, 'code', pp2.code)
                 order by pp2.full_name) from clinic_people.people pp2
                 where exists (select 1 from clinic_people.phone_att_people a2 where a2.person_id = pp2.id)
                    or exists (select 1 from clinic_people.phone_att_log l2 where l2.person_id = pp2.id)), '[]'::jsonb) end)
      into v;
    return v;
  end if;

  -- every other action: the previous function, unchanged
  return clinic_people.hr_phone_attendance_before_selfie(p_action, p_payload);
end $$;

revoke all on function public.hr_phone_attendance(text, jsonb) from public, anon;
grant execute on function public.hr_phone_attendance(text, jsonb) to authenticated;
commit;
