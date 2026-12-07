-- Live dry-run of 20261207450000_hr_phone_selfie — the migration body verbatim (no begin/commit), then checks with the real roles
-- (a plain employee with a fingerprint-device code, an HR account, a plain reception account — docs/LIVE-TESTS.md), then ROLLBACK:
-- nothing stays (the test photos are rows inserted into storage.objects inside this transaction, no file is uploaded).
-- The request IP is set in request.headers like the gateway does (cf-connecting-ip). Prints PASS / FAIL per check.
begin;
set local lock_timeout = '5s';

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

create temp table ps_result(step text, ok boolean, detail text) on commit drop;
do $t$
declare emp_p uuid; emp_a uuid; emp_u uuid; hr_a uuid; hr_u uuid; rec_admin uuid; rec_uid uuid; other_p uuid;
        r jsonb; good text; bad text; n0 bigint; d text := to_char((now() at time zone 'Africa/Cairo')::date, 'YYYY-MM-DD');
        base jsonb := '{"lat":29.9792,"lng":31.1342,"accuracy":8,"device_key":"dryrun-selfie-key-aaaaaaaa"}';
begin
  -- the employee: first active person with a fingerprint-device code and a signed-in login, no HR access, no privileged extra role
  select xr_p.id, xr_a.id, xr_a.user_id into emp_p, emp_a, emp_u
    from clinic_people.people xr_p join public.admins xr_a on xr_a.id = xr_p.admin_id
   where xr_p.status = 'active' and xr_a.active and xr_a.user_id is not null and not coalesce(xr_a.has_hr_access, false)
     and exists (select 1 from clinic_people.device_user_map xr_m where xr_m.person_id = xr_p.id)
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_p.code, xr_p.id limit 1;
  if emp_p is null then raise exception 'مفيش موظف مربوط بكود جهاز البصمة وله حساب للتجربة'; end if;
  -- HR: an active account with HR access (else the owner, super admin)
  select xr_a.id, xr_a.user_id into hr_a, hr_u from public.admins xr_a
   where xr_a.active and xr_a.user_id is not null and xr_a.has_hr_access and xr_a.id <> emp_a order by xr_a.created_at, xr_a.id limit 1;
  if hr_a is null then select xr_a.id, xr_a.user_id into hr_a, hr_u from public.admins xr_a where xr_a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'; end if;
  if hr_u is null then raise exception 'مفيش حساب موارد بشرية للتجربة'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role (and no HR access)
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null and not coalesce(xr_a.has_hr_access, false)
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  select xr_p.id into other_p from clinic_people.people xr_p where xr_p.id <> emp_p order by xr_p.code, xr_p.id limit 1;

  -- HR switches the employee on, from «the center» (203.0.113.77), center = test position, phone unbound
  perform set_config('request.jwt.claims', jsonb_build_object('sub', hr_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', hr_u::text, true);
  perform set_config('request.headers', '{"cf-connecting-ip":"203.0.113.77","x-forwarded-for":"203.0.113.77, 172.16.0.1"}', true);
  perform public.hr_phone_attendance('settings_set', '{"lat":29.9792,"lng":31.1342}');
  begin perform public.hr_phone_attendance('network_add', '{"label":"تجربة السيلفي (rollback)"}'); exception when others then null; end;
  perform public.hr_phone_attendance('set_person', jsonb_build_object('person_id', emp_p, 'enabled', true, 'reason', 'تجربة السيلفي (rollback)'));
  begin perform public.hr_phone_attendance('unbind', jsonb_build_object('person_id', emp_p, 'reason', 'تجربة السيلفي (rollback)')); exception when others then null; end;
  update clinic_people.phone_att_log set at = at - interval '2 minutes' where person_id = emp_p and at > now() - interval '1 minute';

  -- the employee
  perform set_config('request.jwt.claims', jsonb_build_object('sub', emp_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', emp_u::text, true);
  begin r := public.hr_phone_attendance('status');
    insert into ps_result values ('01 status: selfie required + own person_id', (r->>'enabled')::boolean and (r->>'selfie_required')::boolean and r->>'person_id' = emp_p::text, r::text);
  exception when others then insert into ps_result values ('01 status: selfie required + own person_id', false, sqlerrm); end;
  begin r := public.hr_phone_attendance('punch', base || '{"kind":"in"}');
    insert into ps_result values ('02 punch without selfie refused + logged', not (r->>'ok')::boolean and r->>'reason' like '%لازم صورة سيلفي%'
      and exists (select 1 from clinic_people.phone_att_log xl where xl.person_id = emp_p and not xl.ok and xl.reason like '%لازم صورة سيلفي%' and xl.selfie_path is null), r::text);
  exception when others then insert into ps_result values ('02 punch without selfie refused + logged', false, sqlerrm); end;
  begin
    bad := coalesce(other_p, gen_random_uuid())::text || '/' || d || '/' || gen_random_uuid()::text || '.jpg';
    insert into storage.objects(bucket_id, name, owner) values ('hr-phone-selfies', bad, emp_u);
    r := public.hr_phone_attendance('punch', base || jsonb_build_object('kind', 'in', 'selfie_path', bad));
    insert into ps_result values ('03 someone else''s folder refused', not (r->>'ok')::boolean and r->>'reason' like '%مش في ملفك%', r::text);
  exception when others then insert into ps_result values ('03 someone else''s folder refused', false, sqlerrm); end;
  select count(*) into n0 from clinic_people.device_punches;
  begin
    good := emp_p::text || '/' || d || '/' || gen_random_uuid()::text || '.jpg';
    insert into storage.objects(bucket_id, name, owner) values ('hr-phone-selfies', good, emp_u);
    r := public.hr_phone_attendance('punch', base || jsonb_build_object('kind', 'in', 'selfie_path', good));
    insert into ps_result values ('04 fresh own selfie: accepted, path stored, punch recorded', (r->>'ok')::boolean and r->>'selfie_path' = good
      and exists (select 1 from clinic_people.phone_att_log xl where xl.person_id = emp_p and xl.ok and xl.selfie_path = good and xl.punch_id is not null)
      and (select count(*) from clinic_people.device_punches) = n0 + 1, r::text);
  exception when others then insert into ps_result values ('04 fresh own selfie: accepted, path stored, punch recorded', false, sqlerrm); good := null; end;
  update clinic_people.phone_att_log set at = at - interval '2 minutes' where person_id = emp_p and at > now() - interval '1 minute';
  begin r := public.hr_phone_attendance('punch', base || jsonb_build_object('kind', 'out', 'selfie_path', good));
    insert into ps_result values ('05 same photo again refused', good is not null and not (r->>'ok')::boolean and r->>'reason' like '%اتستخدمت%', r::text);
  exception when others then insert into ps_result values ('05 same photo again refused', false, sqlerrm); end;
  begin r := public.hr_phone_attendance('punch', base || jsonb_build_object('kind', 'out', 'selfie_path', emp_p::text || '/' || d || '/' || gen_random_uuid()::text || '.jpg'));
    insert into ps_result values ('06 photo never uploaded refused', not (r->>'ok')::boolean and r->>'reason' like '%مش واصلة%', r::text);
  exception when others then insert into ps_result values ('06 photo never uploaded refused', false, sqlerrm); end;
  begin r := public.hr_phone_attendance('my_archive', '{}');
    insert into ps_result values ('07 my_archive: only own rows, with the photo path', jsonb_array_length(r->'rows') >= 4
      and not exists (select 1 from jsonb_array_elements(r->'rows') xe where xe->>'person_id' <> emp_p::text)
      and exists (select 1 from jsonb_array_elements(r->'rows') xe where xe->>'selfie_path' = good) and r::text not like '%http%', left(r::text, 300));
  exception when others then insert into ps_result values ('07 my_archive: only own rows, with the photo path', false, sqlerrm); end;
  begin perform public.hr_phone_attendance('archive', '{}');
    insert into ps_result values ('08 plain employee: archive refused', false, 'NOT refused');
  exception when others then insert into ps_result values ('08 plain employee: archive refused', sqlerrm like '%للموارد البشرية%', sqlerrm); end;
  begin insert into ps_result values ('09 storage rule: own folder yes, other folder no',
      public.hr_phone_selfie_allowed(good, true) and public.hr_phone_selfie_allowed(good, false) and not public.hr_phone_selfie_allowed(bad, true) and not public.hr_phone_selfie_allowed(bad, false), '');
  exception when others then insert into ps_result values ('09 storage rule: own folder yes, other folder no', false, sqlerrm); end;

  -- plain reception
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin perform public.hr_phone_attendance('archive', '{}');
    insert into ps_result values ('10 plain reception: archive refused', false, 'NOT refused');
  exception when others then insert into ps_result values ('10 plain reception: archive refused', sqlerrm like '%للموارد البشرية%', sqlerrm); end;
  begin insert into ps_result values ('11 plain reception cannot read the photo', not public.hr_phone_selfie_allowed(good, false), '');
  exception when others then insert into ps_result values ('11 plain reception cannot read the photo', false, sqlerrm); end;

  -- HR
  perform set_config('request.jwt.claims', jsonb_build_object('sub', hr_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', hr_u::text, true);
  begin r := public.hr_phone_attendance('archive', jsonb_build_object('person_id', emp_p));
    insert into ps_result values ('12 HR archive: the employee''s attempts with the photo', (r->>'total')::int >= 5
      and exists (select 1 from jsonb_array_elements(r->'rows') xe where xe->>'selfie_path' = good and (xe->>'ok')::boolean)
      and exists (select 1 from jsonb_array_elements(r->'rows') xe where not (xe->>'ok')::boolean), left(r::text, 300));
  exception when others then insert into ps_result values ('12 HR archive: the employee''s attempts with the photo', false, sqlerrm); end;
  begin r := public.hr_phone_attendance('archive', jsonb_build_object('q', (select xr_p.code from clinic_people.people xr_p where xr_p.id = emp_p), 'result', 'ok'));
    insert into ps_result values ('13 HR archive: search by code + accepted only', (r->>'total')::int >= 1
      and not exists (select 1 from jsonb_array_elements(r->'rows') xe where not (xe->>'ok')::boolean), left(r::text, 300));
  exception when others then insert into ps_result values ('13 HR archive: search by code + accepted only', false, sqlerrm); end;
  begin insert into ps_result values ('14 HR can read the photo', public.hr_phone_selfie_allowed(good, false) and not public.hr_phone_selfie_allowed(good, true), '');
  exception when others then insert into ps_result values ('14 HR can read the photo', false, sqlerrm); end;
  begin r := public.hr_phone_attendance('admin');
    insert into ps_result values ('15 previous HR action unchanged', (r->>'can_manage')::boolean, 'admin');
  exception when others then insert into ps_result values ('15 previous HR action unchanged', false, sqlerrm); end;

  insert into ps_result select '16 bucket is private (600 KB, jpeg / webp)', not xb.public and xb.file_size_limit = 614400 and xb.allowed_mime_types @> array['image/jpeg']
    and not xb.allowed_mime_types @> array['image/png'], xb.public::text from storage.buckets xb where xb.id = 'hr-phone-selfies';
  insert into ps_result select '17 storage policies: insert + select only', count(*) filter (where xpol.policyname in ('hr_phone_selfies_insert', 'hr_phone_selfies_select')) = 2
    and count(*) filter (where xpol.cmd in ('UPDATE', 'DELETE', 'ALL') and (coalesce(xpol.qual, '') || coalesce(xpol.with_check, '')) like '%hr-phone-selfies%') = 0, count(*)::text
    from pg_policies xpol where xpol.schemaname = 'storage' and xpol.tablename = 'objects';
  insert into ps_result values ('18 previous function kept, nobody calls it directly',
    to_regprocedure('clinic_people.hr_phone_attendance_before_selfie(text,jsonb)') is not null
    and not has_function_privilege('authenticated', 'clinic_people.hr_phone_attendance_before_selfie(text,jsonb)', 'execute')
    and has_function_privilege('authenticated', 'public.hr_phone_attendance(text,jsonb)', 'execute')
    and not has_function_privilege('anon', 'public.hr_phone_attendance(text,jsonb)', 'execute'), '');
end $t$;
select step, case when ok then 'PASS' else 'FAIL' end result, left(detail, 200) detail from ps_result order by step;
do $$ begin if exists (select 1 from ps_result where not ok) or (select count(*) from ps_result) < 18 then raise exception 'hr phone selfie live check failed'; end if; end $$;
rollback;
