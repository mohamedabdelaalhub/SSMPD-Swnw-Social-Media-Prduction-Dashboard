-- HR «حضور بالموبايل» — check-in / check-out from the employee's own phone, verified by location + the center's network
-- (owner 2026-12-06 via the Finance chat: «طيب كان فيه اوبشن ربط الحضور باللوكيشن، نقدر ننفذه؟» → «نفّذ بالموقع وواي فاي
-- المركز»; mockup docs/ui-references/mockups/hr-phone-attendance.html «موافق، 100 متر كفاية ومن غير سيلفي» + «ايوة ضيف ربط
-- الموبايل»). For employees the fingerprint device can't read; a manager switches it on per person.
--
-- * A punch is stored EXACTLY like a device punch: clinic_people.device_punches on the person's own fingerprint-device code
--   (device_user_map), punch 0 = in / 1 = out. attendance_eval, lateness, early leave, «من البصمة», live presence and payroll
--   read it unchanged (they all join device_punches through the person's one mapping). A person without a device code is refused
--   («اربطه بكود جهاز البصمة الأول»). Device punches are never touched.
-- * Checks on the server (nothing trusted from the browser except the coordinates): the person is switched on; the request's
--   public IP (Cloudflare cf-connecting-ip, else the first x-forwarded-for, else x-real-ip) is one of the center's registered
--   networks; the reported position is within radius_m (100) of the center with accuracy ≤ max_accuracy_m (100) and > 0;
--   the phone is the bound one (first punch binds a random device key, stored hashed; HR can unbind); at most one punch a
--   minute. Every attempt — accepted or refused — is logged in clinic_people.phone_att_log (lat / lng / accuracy / distance /
--   ip / reason) for review.
-- * Tables: phone_att_settings (center lat / lng, radius, accuracy), phone_att_networks (ip + label, «سجّل شبكة المركز من هنا»
--   saves the caller's server-seen IP), phone_att_people (on / off + reason + bound device hash), phone_att_log.
-- * public.hr_phone_attendance(p_action, p_payload):
--     employee: 'status', 'punch' {kind in|out, lat, lng, accuracy, device_key};
--     HR (clinic_people.manage()): 'admin', 'set_person' {person_id, enabled, reason}, 'unbind' {person_id, reason},
--       'settings_set' {lat, lng, radius_m, max_accuracy_m}, 'network_add' {label}, 'network_remove' {id}, 'whoami'.
--   Every HR change is audited in clinic_people.audit.
-- Rollback: supabase/rollbacks/20261206500000_hr_phone_attendance.rollback.sql (punches already recorded stay — they are punches).
begin;
do $g$ begin
  if to_regprocedure('public.hr_phone_attendance(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_people.device_punches') is null or to_regclass('clinic_people.device_user_map') is null then raise exception 'طبّق live_presence الأول'; end if;
end $g$;

create table clinic_people.phone_att_settings(
  id boolean primary key default true check (id),
  lat numeric(9,6), lng numeric(9,6),
  radius_m integer not null default 100 check (radius_m between 20 and 1000),
  max_accuracy_m integer not null default 100 check (max_accuracy_m between 10 and 500),
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now());
insert into clinic_people.phone_att_settings default values;

create table clinic_people.phone_att_networks(
  id uuid primary key default gen_random_uuid(),
  ip text not null check (length(ip) between 3 and 64),
  label text not null check (length(btrim(label)) between 2 and 80),
  active boolean not null default true,
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  removed_by uuid references public.admins(id), removed_at timestamptz);
create unique index phone_att_networks_active_ip on clinic_people.phone_att_networks(ip) where active;

create table clinic_people.phone_att_people(
  person_id uuid primary key references clinic_people.people(id),
  enabled boolean not null default false,
  reason text not null default '',
  device_hash text, bound_at timestamptz,
  set_by uuid references public.admins(id), set_at timestamptz not null default now());

create table clinic_people.phone_att_log(
  id bigint generated always as identity primary key,
  person_id uuid references clinic_people.people(id),
  admin_id uuid references public.admins(id),
  at timestamptz not null default now(),
  kind text not null check (kind in ('in', 'out')),
  ok boolean not null,
  reason text,
  lat numeric(9,6), lng numeric(9,6), accuracy_m numeric, distance_m numeric,
  ip text, device_hash text, punch_id bigint);
create index phone_att_log_person_at on clinic_people.phone_att_log(person_id, at desc);

alter table clinic_people.phone_att_settings enable row level security;
alter table clinic_people.phone_att_networks enable row level security;
alter table clinic_people.phone_att_people enable row level security;
alter table clinic_people.phone_att_log enable row level security;
revoke all on clinic_people.phone_att_settings, clinic_people.phone_att_networks, clinic_people.phone_att_people, clinic_people.phone_att_log
  from public, anon, authenticated;

-- the caller's public IP as the gateway passes it (Cloudflare first)
create function clinic_people.client_ip() returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  with h as (select coalesce(nullif(current_setting('request.headers', true), ''), '{}')::json as j)
  select nullif(btrim(coalesce(nullif(h.j->>'cf-connecting-ip', ''), nullif(split_part(coalesce(h.j->>'x-forwarded-for', ''), ',', 1), ''),
                                nullif(h.j->>'x-real-ip', ''))), '') from h
$$;

-- great-circle distance in metres
create function clinic_people.geo_distance_m(lat1 numeric, lng1 numeric, lat2 numeric, lng2 numeric) returns numeric
language sql immutable as $$
  select round((2 * 6371000 * asin(sqrt(power(sin(radians((lat2 - lat1)::float8) / 2), 2)
    + cos(radians(lat1::float8)) * cos(radians(lat2::float8)) * power(sin(radians((lng2 - lng1)::float8) / 2), 2))))::numeric, 1)
$$;

create function public.hr_phone_attendance(p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); hr boolean; per clinic_people.people%rowtype; pp clinic_people.phone_att_people%rowtype;
        st clinic_people.phone_att_settings%rowtype; v_ip text := clinic_people.client_ip(); today date := (now() at time zone 'Africa/Cairo')::date;
        v_lat numeric; v_lng numeric; v_acc numeric; v_dist numeric; v_kind text; v_key text; v_hash text; v_reason text; m record;
        v_punch bigint; v_net boolean; v_note text; v_id uuid; before jsonb;
begin
  if me is null then raise exception 'سجّل دخولك الأول' using errcode = '42501'; end if;
  hr := clinic_people.manage();
  select * into st from clinic_people.phone_att_settings where id;
  v_net := v_ip is not null and exists (select 1 from clinic_people.phone_att_networks n where n.active and n.ip = v_ip);
  v_note := btrim(coalesce(p_payload->>'reason', p_payload->>'note', ''));

  if p_action = 'status' then
    select * into per from clinic_people.people where admin_id = me;
    if not found then return jsonb_build_object('enabled', false); end if;
    select * into pp from clinic_people.phone_att_people where person_id = per.id;
    return jsonb_build_object('enabled', coalesce(pp.enabled, false), 'name', per.full_name, 'network_ok', v_net,
      'network_label', (select n.label from clinic_people.phone_att_networks n where n.active and n.ip = v_ip limit 1),
      'center_set', st.lat is not null, 'center_lat', st.lat, 'center_lng', st.lng, 'radius_m', st.radius_m, 'max_accuracy_m', st.max_accuracy_m,
      'bound', pp.device_hash is not null, 'mapped', exists (select 1 from clinic_people.device_user_map where person_id = per.id),
      'today', coalesce((select jsonb_agg(jsonb_build_object('at', l.at, 'kind', l.kind) order by l.at) from clinic_people.phone_att_log l
                          where l.person_id = per.id and l.ok and (l.at at time zone 'Africa/Cairo')::date = today), '[]'::jsonb));

  elsif p_action = 'punch' then
    v_kind := p_payload->>'kind';
    if v_kind not in ('in', 'out') then raise exception 'اختار حضور أو انصراف'; end if;
    select * into per from clinic_people.people where admin_id = me;
    if not found then raise exception 'حسابك مش مربوط بملف موظف'; end if;
    select * into pp from clinic_people.phone_att_people where person_id = per.id for update;
    v_lat := nullif(p_payload->>'lat', '')::numeric; v_lng := nullif(p_payload->>'lng', '')::numeric; v_acc := nullif(p_payload->>'accuracy', '')::numeric;
    v_key := btrim(coalesce(p_payload->>'device_key', ''));
    v_hash := case when length(v_key) >= 16 then md5('swnw-phone-att:' || v_key) end;
    if st.lat is not null and v_lat is not null and v_lng is not null then v_dist := clinic_people.geo_distance_m(st.lat, st.lng, v_lat, v_lng); end if;
    select * into m from clinic_people.device_user_map where person_id = per.id order by created_at limit 1;
    v_reason := case
      when not coalesce(pp.enabled, false) then 'الحضور بالموبايل مش متفعّل لك — كلّم الموارد البشرية'
      when m.device_id is null then 'ملفك مش مربوط بكود جهاز البصمة — كلّم الموارد البشرية'
      when st.lat is null then 'مكان المركز لسه ما اتحددش — كلّم الموارد البشرية'
      when not v_net then 'إنت مش على واي فاي المركز — اقفل بيانات الموبايل واتوصل بشبكة المركز'
      when v_lat is null or v_lng is null or v_acc is null then 'الموقع مش واصل — افتح الموقع (GPS) واسمح للمتصفح بيه'
      when v_acc <= 0 then 'الموقع مش طبيعي — اقفل أي برنامج بيغيّر الموقع وجرّب تاني'
      when v_acc > st.max_accuracy_m then 'الموقع مش دقيق كفاية (' || round(v_acc) || ' متر) — قرّب من شباك أو استنى ثواني وجرّب تاني'
      when v_dist > st.radius_m then 'إنت على بعد ' || round(v_dist) || ' متر من المركز — لازم تكون جوه المركز'
      when v_hash is null then 'الموبايل مش متعرّف — حدّث الصفحة وجرّب تاني'
      when pp.device_hash is not null and pp.device_hash <> v_hash then 'ده مش الموبايل المربوط بحسابك — لو غيّرت موبايلك كلّم الموارد البشرية تفك الربط'
      when exists (select 1 from clinic_people.phone_att_log l where l.person_id = per.id and l.ok and l.at > now() - interval '1 minute') then 'اتسجل لك من أقل من دقيقة — استنى شوية'
    end;
    if v_reason is null then
      if pp.device_hash is null then update clinic_people.phone_att_people set device_hash = v_hash, bound_at = now() where person_id = per.id; end if;
      insert into clinic_people.device_punches(device_id, device_user_id, ts, punch, status)
      values (m.device_id, m.device_user_id, date_trunc('second', now()), case v_kind when 'in' then 0 else 1 end, 0)
      on conflict do nothing returning id into v_punch;
    end if;
    insert into clinic_people.phone_att_log(person_id, admin_id, kind, ok, reason, lat, lng, accuracy_m, distance_m, ip, device_hash, punch_id)
    values (per.id, me, v_kind, v_reason is null, v_reason, v_lat, v_lng, v_acc, v_dist, v_ip, v_hash, v_punch);
    return jsonb_build_object('ok', v_reason is null, 'reason', v_reason, 'kind', v_kind, 'at', now(), 'distance_m', v_dist, 'network_ok', v_net,
      'bound_now', v_reason is null and pp.device_hash is null);
  end if;

  -- ---------- HR ----------
  if not hr then raise exception 'إعداد الحضور بالموبايل للموارد البشرية' using errcode = '42501'; end if;
  if p_action = 'admin' then
    return jsonb_build_object('can_manage', true, 'settings', to_jsonb(st) - 'id', 'my_ip', v_ip, 'my_network_ok', v_net,
      'networks', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'ip', n.ip, 'label', n.label, 'created_at', n.created_at,
          'by', (select name from public.admins where id = n.created_by)) order by n.created_at) from clinic_people.phone_att_networks n where n.active), '[]'::jsonb),
      'people', coalesce((select jsonb_agg(jsonb_build_object('person_id', p.id, 'code', p.code, 'name', p.full_name, 'department', p.department,
          'enabled', coalesce(x.enabled, false), 'reason', x.reason, 'set_at', x.set_at, 'bound', x.device_hash is not null, 'bound_at', x.bound_at,
          'mapped', exists (select 1 from clinic_people.device_user_map u where u.person_id = p.id),
          'last_ok', (select max(l.at) from clinic_people.phone_att_log l where l.person_id = p.id and l.ok))
          order by coalesce(x.enabled, false) desc, p.department, p.full_name)
        from clinic_people.people p left join clinic_people.phone_att_people x on x.person_id = p.id
       where p.status <> 'ended' and p.kind <> 'doctor' and clinic_people.visible(p.id)), '[]'::jsonb),
      'refused', coalesce((select jsonb_agg(jsonb_build_object('at', l.at, 'name', p.full_name, 'kind', l.kind, 'reason', l.reason, 'distance_m', l.distance_m)
          order by l.at desc) from (select * from clinic_people.phone_att_log where not ok order by at desc limit 30) l
          left join clinic_people.people p on p.id = l.person_id), '[]'::jsonb));

  elsif p_action = 'whoami' then
    return jsonb_build_object('ip', v_ip, 'network_ok', v_net, 'headers', (select jsonb_object_agg(k, case when k in ('cf-connecting-ip', 'x-forwarded-for', 'x-real-ip') then v end)
      from json_each_text(coalesce(nullif(current_setting('request.headers', true), ''), '{}')::json) e(k, v) where k in ('cf-connecting-ip', 'x-forwarded-for', 'x-real-ip', 'host')));

  elsif p_action = 'set_person' then
    select * into per from clinic_people.people where id = nullif(p_payload->>'person_id', '')::uuid;
    if not found or not clinic_people.visible(per.id) then raise exception 'الموظف مش موجود'; end if;
    if length(v_note) < 3 then raise exception 'اكتب السبب'; end if;
    select to_jsonb(x) into before from clinic_people.phone_att_people x where x.person_id = per.id;
    insert into clinic_people.phone_att_people(person_id, enabled, reason, set_by, set_at)
    values (per.id, coalesce((p_payload->>'enabled')::boolean, false), left(v_note, 300), me, now())
    on conflict (person_id) do update set enabled = excluded.enabled, reason = excluded.reason, set_by = me, set_at = now();
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'phone_att_person', per.id, coalesce(before, '{}'::jsonb), (select to_jsonb(x) from clinic_people.phone_att_people x where x.person_id = per.id));
    return jsonb_build_object('person_id', per.id, 'enabled', coalesce((p_payload->>'enabled')::boolean, false));

  elsif p_action = 'unbind' then
    select * into pp from clinic_people.phone_att_people where person_id = nullif(p_payload->>'person_id', '')::uuid for update;
    if not found or not clinic_people.visible(pp.person_id) then raise exception 'الموظف مش موجود'; end if;
    if length(v_note) < 3 then raise exception 'اكتب السبب'; end if;
    update clinic_people.phone_att_people set device_hash = null, bound_at = null where person_id = pp.person_id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'phone_att_unbind', pp.person_id, jsonb_build_object('bound_at', pp.bound_at), jsonb_build_object('reason', left(v_note, 300)));
    return jsonb_build_object('person_id', pp.person_id, 'bound', false);

  elsif p_action = 'settings_set' then
    before := to_jsonb(st);
    if nullif(p_payload->>'lat', '') is null or nullif(p_payload->>'lng', '') is null
       or (p_payload->>'lat')::numeric not between 21 and 32 or (p_payload->>'lng')::numeric not between 24 and 37 then
      raise exception 'مكان المركز مش مظبوط — استخدم «مكاني دلوقتي» وإنت جوه المركز'; end if;
    update clinic_people.phone_att_settings set lat = round((p_payload->>'lat')::numeric, 6), lng = round((p_payload->>'lng')::numeric, 6),
           radius_m = coalesce(nullif(p_payload->>'radius_m', '')::int, radius_m), max_accuracy_m = coalesce(nullif(p_payload->>'max_accuracy_m', '')::int, max_accuracy_m),
           updated_by = me, updated_at = now() where id returning * into st;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'phone_att_settings', me, before, to_jsonb(st));
    return to_jsonb(st) - 'id';

  elsif p_action = 'network_add' then
    if v_ip is null then raise exception 'السيرفر مش شايف عنوان الشبكة — كلّم الدعم'; end if;
    if length(v_note) < 2 and length(btrim(coalesce(p_payload->>'label', ''))) < 2 then raise exception 'اكتب اسم للشبكة'; end if;
    if v_net then raise exception 'الشبكة دي متسجلة بالفعل'; end if;
    insert into clinic_people.phone_att_networks(ip, label, created_by) values (v_ip, left(btrim(coalesce(nullif(p_payload->>'label', ''), v_note)), 80), me) returning id into v_id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'phone_att_network_add', v_id, '{}'::jsonb, jsonb_build_object('label', left(btrim(coalesce(nullif(p_payload->>'label', ''), v_note)), 80)));
    return jsonb_build_object('id', v_id);

  elsif p_action = 'network_remove' then
    update clinic_people.phone_att_networks set active = false, removed_by = me, removed_at = now()
     where id = nullif(p_payload->>'id', '')::uuid and active returning id into v_id;
    if v_id is null then raise exception 'الشبكة مش موجودة'; end if;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'phone_att_network_remove', v_id, '{}'::jsonb, '{}'::jsonb);
    return jsonb_build_object('id', v_id, 'removed', true);
  end if;
  raise exception 'إجراء غير معروف';
end $$;

revoke all on function clinic_people.client_ip(), clinic_people.geo_distance_m(numeric, numeric, numeric, numeric) from public, anon, authenticated;
revoke all on function public.hr_phone_attendance(text, jsonb) from public, anon;
grant execute on function public.hr_phone_attendance(text, jsonb) to authenticated;
commit;
