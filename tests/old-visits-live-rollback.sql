-- Live dry-run of 20270103700000_old_patients_suggested.sql. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept and nothing is sent.
-- Accounts, patients, the doctor and the two services are invented here; the real people are only COUNTED (the INFO rows: the preview), never printed.
-- Output: one table, FAILURES FIRST. tests/old-visits-live-sql.cjs fails if the two bodies differ from the files, and runs this file on PGlite.
begin;
set local statement_timeout = '120s';
savepoint old_visits_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n int generated always as identity, step text, ok boolean, actual text);
create temp table was as select (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.patients zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.appointments zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.visits zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.orders zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.packages zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.entitlements zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.follow_ups zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.follow_up_events zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.care_plans zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.outbox zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.journal zz) f;
-- >>> migration >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.old_visit_events') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.care_session(text,text)') is null or to_regprocedure('clinic_reception.care_workday(uuid,date,date[])') is null or to_regprocedure('clinic_reception.care_defaults()') is null
     or to_regprocedure('clinic_reception.follow_up_can_change(uuid)') is null or to_regprocedure('clinic_reception.follow_up_text_hidden()') is null then raise exception 'طبّق «خطط المتابعة» (20261224440000) الأول'; end if;
end $$;

create table clinic_reception.old_visit_settings(
  workspace_id uuid primary key references clinic_reception.workspaces(id),
  enabled boolean not null default false,
  window_days int not null default 90 check (window_days between 30 and 730),
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now()
);
create table clinic_reception.old_visit_events(
  id bigint generated always as identity primary key,
  workspace_id uuid not null references clinic_reception.workspaces(id),
  patient_id uuid not null references clinic_reception.patients(id),
  care text not null check (care in ('laser', 'physio')),
  kind text not null check (kind in ('attempt', 'decline', 'restore')),
  note text check (note is null or length(note) <= 200),
  actor_id uuid not null references public.admins(id),
  created_at timestamptz not null default now()
);
create index old_visit_events_patient_idx on clinic_reception.old_visit_events(patient_id, care, id);
alter table clinic_reception.old_visit_settings enable row level security;
alter table clinic_reception.old_visit_events enable row level security;
revoke all on clinic_reception.old_visit_settings, clinic_reception.old_visit_events from public, anon, authenticated;

-- who is on the list, without the suggested day (the counts need no more). Each test is worked out once for everybody, never once a patient or a service: a department is read once, not once a service version.
create function clinic_reception.old_visit_who(p_workspace uuid, p_care text, p_days int)
returns table(patient_id uuid, provider_id uuid, service_id uuid, last_day date, left_n int, expires_on date, declined boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  with t as materialized (select (now() at time zone 'Africa/Cairo')::date d),
  names as materialized (select distinct s.department from clinic_reception.services s where s.workspace_id = p_workspace),
  dept as materialized (select names.department from names where clinic_reception.care_dept(names.department) = p_care),
  mine as materialized (select s.id, s.active, s.name from clinic_reception.services s where s.workspace_id = p_workspace and s.department in (select dept.department from dept)),
  words as materialized (select distinct mine.name from mine),
  sessions as materialized (select words.name from words where clinic_reception.consult_kind(words.name) is null),
  svc as materialized (select mine.id, mine.active from mine join sessions on sessions.name = mine.name),   -- the same services as care_session(department, name) = p_care
  done as materialized (select distinct on (v.patient_id) v.patient_id, o.provider_id, o.service_id, (o.completed_at at time zone 'Africa/Cairo')::date d from clinic_reception.orders o join svc on svc.id = o.service_id join clinic_reception.visits v on v.id = o.visit_id
            where o.workspace_id = p_workspace and o.status = 'completed' and o.completed_at is not null order by v.patient_id, o.completed_at desc, o.id),
  pack as materialized (select p.patient_id, sum(e.quantity - e.used)::int n, min(p.expires_on) e, (array_agg(e.service_id order by p.expires_on, e.visit_no, e.id))[1] service_id
             from clinic_reception.packages p join clinic_reception.entitlements e on e.package_id = p.id and e.quantity > e.used join svc on svc.id = e.service_id, t
            where p.workspace_id = p_workspace and p.status = 'active' and p.expires_on >= t.d group by 1),
  coming as materialized (select b.patient_id from clinic_reception.appointments b join svc on svc.id = b.service_id, t where b.workspace_id = p_workspace and b.status in ('booked', 'arrived') and b.starts_at >= t.d::timestamp at time zone 'Africa/Cairo'),
  waiting as materialized (select f.patient_id from clinic_reception.follow_ups f where f.workspace_id = p_workspace and f.kind = p_care and f.status = 'open'),
  plans as materialized (select c.patient_id, bool_or(c.status = 'declined') no from clinic_reception.care_plans c where c.workspace_id = p_workspace and c.kind = p_care group by 1),
  x as materialized (select coalesce(done.patient_id, pack.patient_id) patient_id, done.d, done.provider_id, pack.n, pack.e, coalesce(pack.service_id, done.service_id) service_id from done full join pack on pack.patient_id = done.patient_id),
  seen as materialized (select distinct on (a.patient_id) a.patient_id, a.provider_id from x join clinic_reception.appointments a on a.patient_id = x.patient_id and a.status <> 'cancelled' join svc on svc.id = a.service_id
            where x.provider_id is null order by a.patient_id, a.starts_at desc, a.id),   -- a package and no session yet: the doctor of his last booking
  y as materialized (select x.* from x cross join t left join plans on plans.patient_id = x.patient_id
         where (x.n is not null or x.d >= t.d - p_days) and not exists (select 1 from coming where coming.patient_id = x.patient_id) and not exists (select 1 from waiting where waiting.patient_id = x.patient_id)
           and (plans.patient_id is null or (x.n is not null and not plans.no)))
  select y.patient_id, pr.id, svc.id, y.d, y.n, y.e,
         coalesce((select e.kind = 'decline' and (y.d is null or (e.created_at at time zone 'Africa/Cairo')::date >= y.d) from clinic_reception.old_visit_events e
                    where e.patient_id = y.patient_id and e.care = p_care and e.kind <> 'attempt' order by e.id desc limit 1), false)
    from y left join svc on svc.id = y.service_id and svc.active
    left join seen on seen.patient_id = y.patient_id
    left join clinic_reception.providers pr on pr.active and pr.id = coalesce(y.provider_id, seen.provider_id)
$$;

-- the suggested day of one doctor; stops at the first day that suits
create function clinic_reception.old_visit_day(p_provider uuid, p_care text, p_from date) returns date
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d date := p_from; days jsonb;
begin
  if p_care = 'laser' then return clinic_reception.care_workday(p_provider, p_from); end if;
  days := clinic_reception.care_defaults()->'physio_days';
  while d < p_from + 14 loop
    d := clinic_reception.care_workday(p_provider, d);      -- the next day he works, from d on
    exit when d >= p_from + 14;
    if days @> to_jsonb(extract(dow from d)::int) then return d; end if;
    d := d + 1;
  end loop;
  return clinic_reception.care_workday(p_provider, p_from);
end $$;

create function clinic_reception.old_visit_rows(p_workspace uuid, p_care text, p_days int)
returns table(patient_id uuid, provider_id uuid, service_id uuid, last_day date, left_n int, expires_on date, suggested date, declined boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  with w as materialized (select z.*, case when p_care = 'laser' then greatest(coalesce(z.last_day + (clinic_reception.care_defaults()->>'laser_every')::int, t.d + 1), t.d + 1) else t.d + 1 end as day
                            from clinic_reception.old_visit_who(p_workspace, p_care, p_days) z cross join (select (now() at time zone 'Africa/Cairo')::date d) t),
  n as materialized (select u.provider_id, u.day, clinic_reception.old_visit_day(u.provider_id, p_care, u.day) suits from (select distinct w.provider_id, w.day from w) u)   -- once a doctor and a day, not once a patient
  select w.patient_id, w.provider_id, w.service_id, w.last_day, w.left_n, w.expires_on, n.suits, w.declined from w join n on n.provider_id is not distinct from w.provider_id and n.day = w.day
$$;

create function public.clinic_reception_old_visits(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; st clinic_reception.old_visit_settings%rowtype; boss boolean := public.has_role('general_manager') or public.has_role('super_admin'); hide boolean := clinic_reception.follow_up_text_hidden();
  today date := (now() at time zone 'Africa/Cairo')::date; k text := p_payload->>'care'; p uuid; why text := left(nullif(btrim(p_payload->>'reason'), ''), 200); gone boolean; v_on boolean;
begin
  me := case when p_action in ('status', 'list', 'switch') then clinic_reception.access(p_workspace, 'view') else clinic_reception.follow_up_can_change(p_workspace) end;
  select * into st from clinic_reception.old_visit_settings where workspace_id = p_workspace;
  v_on := coalesce(st.enabled, false);

  if p_action = 'switch' then
    if not boss then raise exception 'تشغيل القائمة وإيقافها للمدير العام' using errcode = '42501'; end if;
    if jsonb_typeof(p_payload->'on') is distinct from 'boolean' then raise exception 'حدّد التشغيل أو الإيقاف'; end if;
    insert into clinic_reception.old_visit_settings(workspace_id, enabled, updated_by) values (p_workspace, (p_payload->>'on')::boolean, me)
      on conflict (workspace_id) do update set enabled = excluded.enabled, updated_by = excluded.updated_by, updated_at = now();
    return jsonb_build_object('on', (p_payload->>'on')::boolean);
  end if;

  if p_action = 'status' then
    return jsonb_build_object('on', v_on, 'can_switch', boss, 'window_days', coalesce(st.window_days, 90)) || case when not (v_on or boss) then '{}'::jsonb else (
      select jsonb_build_object('counts', jsonb_object_agg(c.care, jsonb_build_object('patients', z.n, 'with_package', z.packs, 'without_a_doctor', z.nodoc))) from unnest(array['laser', 'physio']) c(care),
        lateral (select count(*) n, count(r.left_n) packs, count(*) filter (where r.provider_id is null) nodoc from clinic_reception.old_visit_who(p_workspace, c.care, coalesce(st.window_days, 90)) r where not r.declined) z) end;
  end if;

  if not v_on then raise exception 'قائمة المرضى السابقين متوقفة الآن'; end if;
  if p_action = 'list' then
    return jsonb_build_object('on', true, 'can_switch', boss, 'today', today, 'rows', (select coalesce(jsonb_agg(jsonb_build_object('care', c.care, 'patient_id', r.patient_id,
        'patient_name', case when hide then '••••' else pt.name end, 'phone', case when hide then '' else pt.phone end, 'file_no', case when hide then '••••' else pt.file_no end,
        'provider_id', r.provider_id, 'doctor_name', pr.name, 'service_id', r.service_id, 'service_name', s.name, 'last_day', r.last_day, 'left', r.left_n, 'expires_on', r.expires_on, 'suggested', r.suggested,
        'attempts', (select count(*) from clinic_reception.old_visit_events e where e.patient_id = r.patient_id and e.care = c.care and e.kind = 'attempt'),
        'last_attempt_at', (select max(e.created_at) from clinic_reception.old_visit_events e where e.patient_id = r.patient_id and e.care = c.care and e.kind = 'attempt'),
        'declined', r.declined, 'reason', case when r.declined then case when hide then '••••' else (select e.note from clinic_reception.old_visit_events e where e.patient_id = r.patient_id and e.care = c.care and e.kind = 'decline' order by e.id desc limit 1) end end)
        -- a package that ends first, then who came last
        order by c.care, r.declined, r.expires_on nulls last, r.last_day desc nulls last, r.patient_id), '[]')
      from unnest(array['laser', 'physio']) c(care) cross join lateral clinic_reception.old_visit_rows(p_workspace, c.care, coalesce(st.window_days, 90)) r
      join clinic_reception.patients pt on pt.id = r.patient_id left join clinic_reception.providers pr on pr.id = r.provider_id left join clinic_reception.services s on s.id = r.service_id));
  end if;

  if p_action not in ('attempt', 'decline', 'restore') then raise exception 'إجراء غير معروف'; end if;
  begin p := (p_payload->>'patient_id')::uuid; exception when others then p := null; end;
  if k is null or k not in ('laser', 'physio') then raise exception 'المريض غير موجود في القائمة'; end if;
  perform 1 from clinic_reception.patients where id = p and workspace_id = p_workspace for no key update;   -- two employees on one patient: one after the other
  if not found then raise exception 'المريض غير موجود في القائمة'; end if;
  select r.declined into gone from clinic_reception.old_visit_who(p_workspace, k, coalesce(st.window_days, 90)) r where r.patient_id = p;
  if gone is null then raise exception 'المريض لم يعد في القائمة: له موعد أو خطة الآن'; end if;
  if gone = (p_action = 'decline') and p_action <> 'attempt' then return jsonb_build_object('ok', true); end if;   -- pressed twice: once
  if p_action = 'attempt' and gone then raise exception 'المريض رفض الموعد. أعده إلى القائمة أولًا'; end if;
  if p_action = 'decline' and length(coalesce(why, '')) < 3 then raise exception 'اكتب سبب الرفض'; end if;
  insert into clinic_reception.old_visit_events(workspace_id, patient_id, care, kind, note, actor_id) values (p_workspace, p, k, p_action, case when p_action = 'decline' then why end, me);
  return jsonb_build_object('ok', true);
end $$;

revoke all on function clinic_reception.old_visit_who(uuid, text, int) from public, anon, authenticated;
revoke all on function clinic_reception.old_visit_day(uuid, text, date) from public, anon, authenticated;
revoke all on function clinic_reception.old_visit_rows(uuid, text, int) from public, anon, authenticated;
revoke all on function public.clinic_reception_old_visits(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_old_visits(uuid, text, jsonb) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< migration <<<
insert into dry(step, ok, actual) select '01 the file changes no row (patients, bookings, packages, plans, follow-ups, messages, journal)', w.f = z.f, null from was w, (select (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.patients zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.appointments zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.visits zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.orders zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.packages zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.entitlements zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.follow_ups zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.follow_up_events zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.care_plans zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.outbox zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.journal zz) f) z;
insert into dry(step, ok, actual) select '02 closed: both tables and the helpers', not (has_table_privilege('authenticated', 'clinic_reception.old_visit_events', 'select') or has_table_privilege('authenticated', 'clinic_reception.old_visit_settings', 'select')
  or has_function_privilege('authenticated', 'clinic_reception.old_visit_rows(uuid,text,int)', 'execute') or has_function_privilege('authenticated', 'clinic_reception.old_visit_who(uuid,text,int)', 'execute') or has_function_privilege('authenticated', 'clinic_reception.old_visit_day(uuid,text,date)', 'execute') or has_function_privilege('anon', 'public.clinic_reception_old_visits(uuid,text,jsonb)', 'execute')), null;
insert into dry(step, ok, actual) select '03 the read-only wall is on both tables', count(*) = 2 or to_regprocedure('public.ro_wall_attach()') is null, count(*)::text from pg_trigger t where t.tgname = '_ro_wall' and t.tgrelid in ('clinic_reception.old_visit_events'::regclass, 'clinic_reception.old_visit_settings'::regclass);
insert into dry(step, ok, actual) select '04 off everywhere', count(*) = 0, count(*)::text from clinic_reception.old_visit_settings;
insert into dry(step, ok, actual) select 'preview ' || c.care || ': patients / with a package / without a doctor', null, (select count(*) || ' / ' || count(r.left_n) || ' / ' || count(*) filter (where r.provider_id is null) from clinic_reception.old_visit_rows(w.id, c.care, 90) r)
  from (select id from clinic_reception.workspaces where mode = 'live' order by id limit 1) w, unnest(array['laser', 'physio']) c(care);
insert into dry(step, ok, actual) select 'preview ' || c.care || ': with the last year instead of 90 days', null, (select count(*)::text from clinic_reception.old_visit_rows(w.id, c.care, 365) r)
  from (select id from clinic_reception.workspaces where mode = 'live' order by id limit 1) w, unnest(array['laser', 'physio']) c(care);

create function pg_temp.act(p_user uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', coalesce(json_build_object('sub', p_user, 'role', 'authenticated')::text, ''), true); perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true); end $f$;
create function pg_temp.ov(p_user uuid, p_ws uuid, p_action text, p jsonb default '{}') returns jsonb language plpgsql as $f$ declare r jsonb; begin
  perform pg_temp.act(p_user); set local role authenticated;
  begin r := public.clinic_reception_old_visits(p_ws, p_action, p); exception when others then r := jsonb_build_object('error', sqlstate || ' ' || sqlerrm); end;
  reset role; perform pg_temp.act(null); return r; end $f$;
do $t$
declare ws uuid; u uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid()]; a uuid[] := '{}'; x uuid; r jsonb; b jsonb; prov uuid := gen_random_uuid(); sl uuid := gen_random_uuid(); sp uuid := gen_random_uuid(); pt uuid[] := array[gen_random_uuid(), gen_random_uuid()];
  t date := (now() at time zone 'Africa/Cairo')::date; at text := 'start'; f0 text; f1 text; ap uuid; v uuid; i int; t0 timestamptz; ms int;
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  at := 'accounts'; perform pg_temp.act(null);
  insert into auth.users(id, aud, role, email, created_at, updated_at) select y, 'authenticated', 'authenticated', 'old-' || left(y::text, 8) || '@invalid.test', now(), now() from unnest(u) y;
  for i in 1..3 loop
    insert into public.admins(user_id, email, name, role, active) values (u[i], 'old-' || left(u[i]::text, 8) || '@invalid.test', (array['استقبال تجربة القائمة', 'مدير تجربة القائمة', 'مشرف تجربة القائمة'])[i], (array['reception', 'general_manager', 'system_supervisor'])[i], true) returning id into x; a := a || x;
    if i < 3 and to_regclass('public.admin_branches') is not null then execute 'insert into public.admin_branches(admin_id, branch_id) select $1, w.branch_id from clinic_reception.workspaces w where w.id = $2 and w.branch_id is not null on conflict do nothing' using x, ws; end if;
    if i < 3 then insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, x, case i when 1 then array['view','book'] else array['view','manage'] end) on conflict do nothing; end if;
  end loop;
  at := 'patients';
  for i in 1..2 loop insert into clinic_reception.patients(id, workspace_id, file_no, name, phone, created_by) values (pt[i], ws, 'ZZ-OLD-' || left(pt[i]::text, 8), (array['مريضة تجربة ليزر', 'مريض تجربة طبيعي'])[i], '019' || lpad((floor(random() * 100000000))::int::text, 8, '0'), a[1]); end loop;
  at := 'the doctor, the services and the sessions of before';
  insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers, to_jsonb(y) || jsonb_build_object('id', prov, 'name', 'طبيب تجربة القائمة', 'doctor_key', null, 'active', true, 'department', 'قسم تجربة'))).* from (select * from clinic_reception.providers where workspace_id = ws order by id limit 1) y;
  for i in 1..2 loop insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(y) || jsonb_build_object('id', (array[sl, sp])[i], 'code', 'ZZ-OLD-' || left((array[sl, sp])[i]::text, 8), 'name', (array['جلسة ليزر تجربة القائمة', 'جلسة طبيعي تجربة القائمة'])[i], 'active', true, 'department', (array['الجلدية والتجميل', 'العلاج الطبيعي'])[i]))).*
    from (select * from clinic_reception.services where workspace_id = ws order by id limit 1) y; end loop;
  execute 'set local session_replication_role = replica';
  for i in 1..2 loop
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by) values (ws, pt[i], prov, (array[sl, sp])[i], now() - interval '30 days', now() - interval '30 days' + interval '15 minutes', 'completed', a[1]) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (ws, ap, pt[i], 'completed', a[1]) returning id into v;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by, completed_at) values (ws, v, (array[sl, sp])[i], prov, 100, '{}', 'completed', a[1], now() - interval '30 days');
  end loop;
  execute 'set local session_replication_role = origin';
  f0 := (select (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.patients zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.appointments zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.visits zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.orders zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.packages zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.entitlements zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.follow_ups zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.follow_up_events zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.care_plans zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.outbox zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.journal zz) f);

  at := 'off'; r := pg_temp.ov(u[1], ws, 'status'); insert into dry(step, ok, actual) values ('10 off: reception sees nothing, not even the counts', coalesce(r->>'on' = 'false' and not r ? 'counts' and r->>'can_switch' = 'false', false), r::text);
  r := pg_temp.ov(u[1], ws, 'list'); insert into dry(step, ok, actual) values ('11 off: the list is refused', coalesce(r->>'error' like '%متوقفة%', false), r->>'error');
  r := pg_temp.ov(u[1], ws, 'switch', '{"on":true}'); insert into dry(step, ok, actual) values ('12 reception cannot turn it on', coalesce(r->>'error' like '42501%', false), r->>'error');
  r := pg_temp.ov(u[2], ws, 'status'); insert into dry(step, ok, actual) values ('13 the manager sees the counts before turning it on', coalesce((r#>>'{counts,laser,patients}')::int >= 1 and (r#>>'{counts,physio,patients}')::int >= 1 and r->>'can_switch' = 'true', false), coalesce(r->>'error', r->>'counts'));
  r := pg_temp.ov(u[2], ws, 'switch', '{"on":true}'); insert into dry(step, ok, actual) values ('14 the manager turns it on', coalesce(r->>'on' = 'true', false), r::text);
  at := 'list'; r := pg_temp.ov(u[1], ws, 'list');
  select y into b from jsonb_array_elements(r->'rows') y where y->>'patient_id' = pt[1]::text; insert into dry(step, ok, actual) values ('20 laser: on the list, his doctor and service, a day after today', coalesce(b->>'care' = 'laser' and b->>'provider_id' = prov::text and b->>'service_id' = sl::text and (b->>'suggested')::date > t and b->>'patient_name' = 'مريضة تجربة ليزر', false), coalesce(r->>'error', b->>'suggested'));
  select y into b from jsonb_array_elements(r->'rows') y where y->>'patient_id' = pt[2]::text; insert into dry(step, ok, actual) values ('21 physiotherapy: on the list, within two weeks', coalesce(b->>'care' = 'physio' and (b->>'suggested')::date between t + 1 and t + 15, false), coalesce(r->>'error', b->>'suggested'));
  insert into dry(step, ok, actual) select '22 as many rows as the count says', count(*) = (pg_temp.ov(u[1], ws, 'status')#>>'{counts,laser,patients}')::int + (pg_temp.ov(u[1], ws, 'status')#>>'{counts,physio,patients}')::int, count(*)::text from jsonb_array_elements(r->'rows') y where y->>'declined' = 'false';
  insert into dry(step, ok, actual) select '23 nobody on the list has a coming laser or physiotherapy booking', count(*) = 0, count(*)::text from jsonb_array_elements(r->'rows') y join clinic_reception.appointments z on z.patient_id = (y->>'patient_id')::uuid and z.status = 'booked' and z.starts_at > now() join clinic_reception.services s on s.id = z.service_id and clinic_reception.care_session(s.department, s.name) = y->>'care';
  at := 'speed'; t0 := clock_timestamp(); r := pg_temp.ov(u[1], ws, 'list'); ms := extract(epoch from clock_timestamp() - t0) * 1000; t0 := clock_timestamp(); b := pg_temp.ov(u[1], ws, 'status');
  insert into dry(step, ok, actual) values ('24 the list and the counts answer in under 1 second each', not r ? 'error' and ms < 1000 and extract(epoch from clock_timestamp() - t0) * 1000 < 1000, 'list ' || ms || ' ms, counts ' || (extract(epoch from clock_timestamp() - t0) * 1000)::int || ' ms');
  at := 'supervisor';
  if to_regprocedure('public.ro_is_sup_user()') is not null then r := pg_temp.ov(u[3], ws, 'list'); insert into dry(step, ok, actual) select '30 the read-only supervisor: rows, and no name, phone or file number', coalesce(count(*) > 0 and count(*) filter (where y->>'patient_name' <> '••••' or y->>'phone' <> '' or y->>'file_no' <> '••••') = 0, false), coalesce(r->>'error', count(*)::text) from jsonb_array_elements(r->'rows') y;
    if exists (select 1 from pg_trigger y where y.tgname = '_ro_wall' and y.tgrelid = 'clinic_reception.old_visit_events'::regclass) then   -- always on the server; not in the local database of CI
      r := pg_temp.ov(u[3], ws, 'attempt', jsonb_build_object('care', 'laser', 'patient_id', pt[1])); insert into dry(step, ok, actual) values ('31 … and he records nothing', r ? 'error', left(r->>'error', 120)); end if; end if;
  at := 'record'; r := pg_temp.ov(u[1], ws, 'attempt', jsonb_build_object('care', 'laser', 'patient_id', pt[1])); b := pg_temp.ov(u[1], ws, 'decline', jsonb_build_object('care', 'physio', 'patient_id', pt[2], 'reason', 'سبب تجربة'));
  insert into dry(step, ok, actual) select '40 «called» and «does not want it» are kept', r->>'ok' = 'true' and b->>'ok' = 'true' and count(*) filter (where y->>'patient_id' = pt[1]::text and y->>'attempts' = '1') = 1 and count(*) filter (where y->>'patient_id' = pt[2]::text and y->>'declined' = 'true' and y->>'reason' = 'سبب تجربة') = 1, coalesce(r->>'error', b->>'error') from jsonb_array_elements(pg_temp.ov(u[1], ws, 'list')->'rows') y;
  f1 := (select (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.patients zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.appointments zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.visits zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.orders zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.packages zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.entitlements zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.follow_ups zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.follow_up_events zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.care_plans zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.outbox zz) || ':' || (select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) from clinic_reception.journal zz) f); insert into dry(step, ok, actual) values ('41 no patient, booking, package, plan, follow-up or message was written', f0 = f1, null);
  at := 'booked'; execute 'set local session_replication_role = replica'; insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by) values (ws, pt[1], prov, sl, now() + interval '3 days', now() + interval '3 days' + interval '15 minutes', 'booked', a[1]); execute 'set local session_replication_role = origin';
  insert into dry(step, ok, actual) select '50 once booked he is not on the list', count(*) = 0, count(*)::text from jsonb_array_elements(pg_temp.ov(u[1], ws, 'list')->'rows') y where y->>'patient_id' = pt[1]::text;
  r := pg_temp.ov(u[2], ws, 'switch', '{"on":false}'); r := pg_temp.ov(u[1], ws, 'list'); insert into dry(step, ok, actual) values ('51 turned off: closed again', coalesce(r->>'error' like '%متوقفة%', false), r->>'error');
exception when others then reset role; execute 'set local session_replication_role = origin'; perform pg_temp.act(null);
  insert into dry(step, ok, actual) values ('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm);
end $t$;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function if exists public.clinic_reception_old_visits(uuid, text, jsonb);
drop function if exists clinic_reception.old_visit_rows(uuid, text, int);
drop function if exists clinic_reception.old_visit_day(uuid, text, date);
drop function if exists clinic_reception.old_visit_who(uuid, text, int);
drop table if exists clinic_reception.old_visit_events;
drop table if exists clinic_reception.old_visit_settings;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry(step, ok, actual) select '90 after the rollback file: nothing of it is left', to_regclass('clinic_reception.old_visit_events') is null and to_regclass('clinic_reception.old_visit_settings') is null and not exists (select 1 from pg_proc where proname in ('old_visit_rows', 'old_visit_who', 'old_visit_day', 'clinic_reception_old_visits')), null;
select step, case when ok is null then 'INFO' when ok then 'PASS' else 'FAIL' end result, actual from dry order by coalesce(ok, step like 'preview%'), n;
rollback;
