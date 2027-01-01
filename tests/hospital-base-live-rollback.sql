-- The shared base of the hospital support services.
-- A dry run of 20261230100000_hospital_support_base.sql on the live server, after the files before it are applied. Invented accounts (@invalid.test) and invented patients only.
-- ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified. Run as postgres. Output: ONE table, failures first.
begin;
savepoint hospital_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regnamespace('hospital') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('inpatient.setup_branch(uuid, uuid)') is null then raise exception 'طبّق 20261229100000 الأول'; end if;
end $$;

create schema hospital;
revoke all on schema hospital from public, anon, authenticated;

-- ───────────────────────── tables ─────────────────────────
create table hospital.branches (
  branch_id uuid primary key references public.inventory_branches(id),
  support_on boolean not null default false,                                   -- THE switch
  color text check (color ~ '^#[0-9A-Fa-f]{6}$'),
  setup_mode boolean not null default true                                     -- «وضع التجهيز»: invented people only; the screens say so
);
-- the catalogue: a later migration adds its own service, duties and settings here (data, not code)
create table hospital.services (code text primary key check (code ~ '^[a-z_]{3,30}$'), name text not null, sort integer not null default 50);
create table hospital.duties (code text primary key check (code ~ '^[a-z_]{3,40}$'), name text not null, services text[] not null check (cardinality(services) > 0), sort integer not null default 50);
create table hospital.setting_keys (
  key text primary key check (key ~ '^[a-z_]{3,50}$'), service text not null references hospital.services(code), label text not null,
  kind text not null check (kind in ('int', 'bool', 'times', 'lines')), unit text not null default '', lo integer, hi integer,
  start jsonb,                                                                 -- the approved value; null = nobody has set it yet, never guess
  required boolean not null default false, note text not null default '', sort integer not null default 50
);
create table hospital.branch_services (
  branch_id uuid not null references hospital.branches(branch_id), service text not null references hospital.services(code),
  is_on boolean not null default false, on_at timestamptz, changed_by uuid references public.admins(id), changed_at timestamptz not null default now(), primary key (branch_id, service)
);
-- «who does what»
create table hospital.assignments (
  id bigint generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id), duty text not null references hospital.duties(code),
  admin_id uuid not null references public.admins(id), given_by uuid not null references public.admins(id), given_at timestamptz not null default now(),
  ended_by uuid references public.admins(id), ended_at timestamptz, check ((ended_at is null) = (ended_by is null))
);
create unique index assignments_one_open on hospital.assignments(branch_id, duty, admin_id) where ended_at is null;
create index assignments_person on hospital.assignments(admin_id) where ended_at is null;
create table hospital.settings (
  branch_id uuid not null references hospital.branches(branch_id), key text not null references hospital.setting_keys(key), value jsonb,
  updated_by uuid not null references public.admins(id), updated_at timestamptz not null default now(), primary key (branch_id, key)
);
create table hospital.setting_history (
  id bigint generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id), key text not null, before jsonb, after jsonb,
  by_id uuid not null references public.admins(id), at timestamptz not null default now()
);
-- names a hospital adds itself: offices, areas, floors, departments, machines…
create table hospital.places (
  id integer generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id),
  kind text not null check (kind ~ '^[a-z_]{3,30}$'), name text not null check (length(btrim(name)) between 1 and 60), active boolean not null default true,
  unique (branch_id, kind, name), unique (id, branch_id)
);
create table hospital.audit (
  id bigint generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id), service text not null, at timestamptz not null default now(),
  actor_id uuid references public.admins(id), action text not null, object text not null, before jsonb, after jsonb, reason text not null default ''
);
create index audit_recent on hospital.audit(branch_id, id desc);
create table hospital.numbers (branch_id uuid not null references hospital.branches(branch_id), kind text not null, last integer not null default 0, primary key (branch_id, kind));
-- pictures. kind «id» = an identity card: never in a list, opened with a reason by a person who has the duty id_viewer, and each opening is a row in private_views
create table hospital.files (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), service text not null references hospital.services(code),
  kind text not null check (kind in ('id', 'photo')), mime text not null check (mime in ('image/jpeg', 'image/png', 'image/webp')),
  bytes bytea not null check (octet_length(bytes) between 100 and 1500000), about text not null default '' check (length(about) <= 200),
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), unique (id, branch_id)
);
create table hospital.private_views (
  id bigint generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id), service text not null, kind text not null, object text not null,
  admin_id uuid not null references public.admins(id), at timestamptz not null default now(), reason text not null check (length(btrim(reason)) >= 3)
);
create index private_views_object on hospital.private_views(branch_id, object);
create table hospital.approvals (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), service text not null references hospital.services(code), object text not null,
  made_by uuid not null references public.admins(id), made_at timestamptz not null default now(), state text not null default 'waiting' check (state in ('waiting', 'approved', 'rejected')),
  unique (id, branch_id)
);
create table hospital.approval_steps (
  approval_id uuid not null, branch_id uuid not null, step integer not null, duty text not null references hospital.duties(code), state text not null default 'waiting' check (state in ('waiting', 'approved', 'rejected')),
  by_id uuid references public.admins(id), at timestamptz, note text not null default '' check (length(note) <= 500), primary key (approval_id, step),
  foreign key (approval_id, branch_id) references hospital.approvals(id, branch_id), check ((state = 'waiting') = (by_id is null)), check (state <> 'rejected' or length(btrim(note)) >= 3)
);
create unique index approval_steps_one_person on hospital.approval_steps(approval_id, by_id);   -- one person never gives two approvals, whoever writes
create table hospital.notices (
  id bigint generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id), service text not null references hospital.services(code),
  duty text not null references hospital.duties(code), title text not null, body text not null default '', urgent boolean not null default false, at timestamptz not null default now()
);
create table hospital.notice_seen (notice_id bigint not null references hospital.notices(id), branch_id uuid not null, admin_id uuid not null references public.admins(id), at timestamptz not null default now(), primary key (notice_id, admin_id));

alter table hospital.branches enable row level security;
alter table hospital.services enable row level security;
alter table hospital.duties enable row level security;
alter table hospital.setting_keys enable row level security;
alter table hospital.branch_services enable row level security;
alter table hospital.assignments enable row level security;
alter table hospital.settings enable row level security;
alter table hospital.setting_history enable row level security;
alter table hospital.places enable row level security;
alter table hospital.audit enable row level security;
alter table hospital.numbers enable row level security;
alter table hospital.files enable row level security;
alter table hospital.private_views enable row level security;
alter table hospital.approvals enable row level security;
alter table hospital.approval_steps enable row level security;
alter table hospital.notices enable row level security;
alter table hospital.notice_seen enable row level security;
revoke all on hospital.branches, hospital.services, hospital.duties, hospital.setting_keys, hospital.branch_services, hospital.assignments, hospital.settings, hospital.setting_history, hospital.places,
  hospital.audit, hospital.numbers, hospital.files, hospital.private_views, hospital.approvals, hospital.approval_steps, hospital.notices, hospital.notice_seen from public, anon, authenticated;

-- ───────────────────────── who ─────────────────────────
-- does the caller have one of these duties in this branch? The super admin has them all.
create function hospital.has_duty(p_branch uuid, p_duties text[]) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.has_role('super_admin') or exists (select 1 from hospital.assignments where branch_id = p_branch and admin_id = public.my_admin_id() and ended_at is null and duty = any(p_duties)) $$;
-- THE door of every service. p_duties null = any duty in the service (reading); otherwise one of them. Answers with the caller's id.
create function hospital.access(p_branch uuid, p_service text, p_duties text[] default null) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if p_branch is null or not public.can_see_branch(p_branch) or not exists (select 1 from hospital.branches where branch_id = p_branch and support_on)
     or not exists (select 1 from hospital.branch_services where branch_id = p_branch and service = p_service and is_on)
    then raise exception 'هذه الخدمة غير متاحة في هذا الفرع' using errcode = '42501'; end if;
  if not hospital.has_duty(p_branch, coalesce(p_duties, (select array_agg(code) from hospital.duties where p_service = any(services))))
    then raise exception 'ليس لديك صلاحية على هذا الإجراء' using errcode = '42501'; end if;
  if not public.patient_branch_ok(p_branch) then raise exception 'اختر المستشفى من «الفرع» أعلى الشاشة' using errcode = '42501'; end if;
  return me;
end $$;
create function hospital.admin_access(p_branch uuid) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not public.has_role('super_admin') or not public.can_see_branch(p_branch) or not exists (select 1 from hospital.branches where branch_id = p_branch and support_on)
    then raise exception 'الإعداد للسوبر أدمن فقط' using errcode = '42501'; end if;
  return me;
end $$;

-- ───────────────────────── small shared pieces ─────────────────────────
create function hospital.log(p_branch uuid, p_service text, p_actor uuid, p_action text, p_object text, p_before jsonb default null, p_after jsonb default null, p_reason text default '') returns void
language sql security definer set search_path = pg_catalog, public as $$
  insert into hospital.audit(branch_id, service, actor_id, action, object, before, after, reason) values (p_branch, p_service, p_actor, p_action, p_object, p_before, p_after, coalesce(p_reason, '')) $$;
create function hospital.day(p timestamptz) returns date language sql stable set search_path = pg_catalog as $$ select (p at time zone 'Africa/Cairo')::date $$;
create function hospital.who(p uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$ select name from public.admins where id = p $$;
-- a text the person must write: hospital.need(p->>'x', 2, 120, 'اكتب …')
create function hospital.need(p text, p_min integer, p_max integer, p_message text) returns text language plpgsql immutable set search_path = pg_catalog as $$
begin if length(btrim(coalesce(p, ''))) not between p_min and p_max then raise exception '%', p_message; end if; return btrim(p); end $$;
-- a choice from a list: hospital.pick(p->>'x', array[…], 'اختر …')
create function hospital.pick(p text, p_of text[], p_message text) returns text language plpgsql immutable set search_path = pg_catalog as $$
begin if p is null or not p = any(p_of) then raise exception '%', p_message; end if; return p; end $$;
-- a number the person typed: hospital.num(p->>'x', 0, 9999, 'اكتب …')
create function hospital.num(p text, p_min numeric, p_max numeric, p_message text) returns numeric language plpgsql immutable set search_path = pg_catalog as $$
begin if coalesce(btrim(p), '') !~ '^\d{1,9}(\.\d{1,3})?$' or btrim(p)::numeric not between p_min and p_max then raise exception '%', p_message; end if; return btrim(p)::numeric; end $$;
-- a drawn signature: the strokes in a 300 × 120 box, as the screen's pad writes them («M12 40L13 41…»)
create function hospital.sig(p text) returns text language plpgsql immutable set search_path = pg_catalog as $$
begin if coalesce(p, '') !~ '^M[ML0-9 .]+$' or length(p) not between 20 and 20000 then raise exception 'التوقيع مطلوب'; end if; return p; end $$;
-- the next number of a kind in a branch, never the same twice: hospital.next_no(branch, 'exit', 'خ-')
create function hospital.next_no(p_branch uuid, p_kind text, p_prefix text, p_width integer default 4) returns text language plpgsql security definer set search_path = pg_catalog, public as $$
declare n integer;
begin
  insert into hospital.numbers(branch_id, kind, last) values (p_branch, p_kind, 1) on conflict (branch_id, kind) do update set last = hospital.numbers.last + 1 returning last into n;
  return p_prefix || lpad(n::text, greatest(p_width, length(n::text)), '0');
end $$;

-- ───────────────────────── settings with history ─────────────────────────
-- the value in this branch, or the approved start value, or null (nobody has set it: the screen says so)
create function hospital.setting(p_branch uuid, p_key text) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select nullif(case when exists (select 1 from hospital.settings where branch_id = p_branch and key = p_key) then (select value from hospital.settings where branch_id = p_branch and key = p_key)
              else (select start from hospital.setting_keys where key = p_key) end, 'null'::jsonb) $$;
create function hospital.setting_int(p_branch uuid, p_key text) returns integer language sql stable security definer set search_path = pg_catalog, public as $$ select (hospital.setting(p_branch, p_key) #>> '{}')::integer $$;
create function hospital.set_setting(p_branch uuid, p_key text, p_value jsonb, p_me uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare k hospital.setting_keys; v jsonb := nullif(p_value, 'null'::jsonb); was jsonb := hospital.setting(p_branch, p_key);
begin
  select * into k from hospital.setting_keys where key = p_key;
  if not found then raise exception 'إعداد غير معروف'; end if;
  if v is null then if k.required then raise exception '%: مطلوب', k.label; end if;
  elsif k.kind = 'int' then if v #>> '{}' !~ '^\d{1,6}$' or (v #>> '{}')::int not between coalesce(k.lo, 0) and coalesce(k.hi, 999999) then raise exception '%: اكتب رقمًا من % إلى %', k.label, coalesce(k.lo, 0), coalesce(k.hi, 999999); end if; v := to_jsonb((v #>> '{}')::int);
  elsif k.kind = 'bool' then if jsonb_typeof(v) <> 'boolean' then raise exception '%: اختر', k.label; end if;
  else
    if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) not between 1 and 20 or exists (select 1 from jsonb_array_elements(v) x where jsonb_typeof(x) <> 'string') then raise exception '%: اكتب قيمة واحدة على الأقل', k.label; end if;
    if k.kind = 'times' then
      if exists (select 1 from jsonb_array_elements_text(v) x where x !~ '^([01]\d|2[0-3]):[0-5]\d$') then raise exception '%: اكتب المواعيد مثل 08:00', k.label; end if;
      v := (select jsonb_agg(x order by x) from (select distinct x from jsonb_array_elements_text(v) x) q);
    else v := (select jsonb_agg(left(btrim(x), 80) order by n) from jsonb_array_elements_text(v) with ordinality u(x, n) where btrim(x) <> ''); if v is null then raise exception '%: اكتب قيمة واحدة على الأقل', k.label; end if;
    end if;
  end if;
  if v is not distinct from was then return; end if;
  insert into hospital.settings(branch_id, key, value, updated_by) values (p_branch, p_key, v, p_me) on conflict (branch_id, key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  insert into hospital.setting_history(branch_id, key, before, after, by_id) values (p_branch, p_key, was, v, p_me);
end $$;

-- ───────────────────────── protected pictures ─────────────────────────
-- the screen sends {"mime","b64"}: hospital.file_add(branch, 'security', 'id', 'مرافق …', p->'picture', me) → the file's id. A list shows only that a picture exists.
create function hospital.file_add(p_branch uuid, p_service text, p_kind text, p_about text, p_data jsonb, p_me uuid) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare b bytea; v uuid; m text := p_data->>'mime';
begin
  if jsonb_typeof(p_data) is distinct from 'object' or coalesce(p_data->>'b64', '') = '' then raise exception 'أرفق الصورة'; end if;
  if length(p_data->>'b64') > 2100000 then raise exception 'الصورة أكبر من المسموح'; end if;
  begin b := decode(p_data->>'b64', 'base64'); exception when others then raise exception 'الصورة غير صالحة'; end;
  if coalesce(case when m = 'image/jpeg' then substr(b, 1, 3) = '\xffd8ff'::bytea when m = 'image/png' then substr(b, 1, 4) = '\x89504e47'::bytea when m = 'image/webp' then substr(b, 9, 4) = '\x57454250'::bytea end, false) is not true
    or octet_length(b) < 100 then raise exception 'الصورة غير صالحة'; end if;
  if octet_length(b) > 1500000 then raise exception 'الصورة أكبر من المسموح'; end if;
  insert into hospital.files(branch_id, service, kind, mime, bytes, about, by_id) values (p_branch, p_service, p_kind, m, b, left(p_about, 200), p_me) returning id into v;
  return v;
end $$;
-- anything private that is shown on request (a picture, a national number): one row per opening, before it is shown
create function hospital.private_open(p_branch uuid, p_service text, p_kind text, p_object text, p_reason text, p_me uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'اختر سبب الاطلاع'; end if;
  insert into hospital.private_views(branch_id, service, kind, object, admin_id, reason) values (p_branch, p_service, p_kind, p_object, p_me, left(btrim(p_reason), 200));
end $$;
create function public.hospital_file(p_branch uuid, p_file uuid, p_reason text default null) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare f hospital.files; me uuid;
begin
  select * into f from hospital.files where id = p_file and branch_id = p_branch;
  if not found then
    if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
    raise exception 'الصورة غير موجودة' using errcode = '42501';
  end if;
  me := hospital.access(p_branch, f.service, case when f.kind = 'id' then array['id_viewer'] end);
  if f.kind = 'id' then perform hospital.private_open(p_branch, f.service, 'file', f.id::text, p_reason, me); end if;
  return jsonb_build_object('mime', f.mime, 'b64', translate(encode(f.bytes, 'base64'), E'\n', ''));
end $$;

-- ───────────────────────── approvals ─────────────────────────
-- opens it: hospital.approval_open(branch, 'security', '<object id>', array['security_manager','admin_manager'], me) → keep the id on your row
create function hospital.approval_open(p_branch uuid, p_service text, p_object text, p_duties text[], p_me uuid) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare v uuid;
begin
  insert into hospital.approvals(branch_id, service, object, made_by) values (p_branch, p_service, p_object, p_me) returning id into v;
  insert into hospital.approval_steps(approval_id, branch_id, step, duty) select v, p_branch, n, d from unnest(p_duties) with ordinality u(d, n);
  return v;
end $$;
-- signs ONE step: the person needs that step's duty, is not the maker, and has not signed another step. Answers with the state of the whole: waiting / approved / rejected
create function hospital.approval_sign(p_branch uuid, p_approval uuid, p_duty text, p_ok boolean, p_note text, p_me uuid) returns text language plpgsql security definer set search_path = pg_catalog, public as $$
declare a hospital.approvals; s hospital.approval_steps; v text;
begin
  select * into a from hospital.approvals where id = p_approval and branch_id = p_branch for update;
  if not found then raise exception 'الطلب غير موجود'; end if;
  if a.state <> 'waiting' then raise exception 'انتهت الموافقة على هذا الطلب'; end if;
  if p_ok is null then raise exception 'اختر الموافقة أو الرفض'; end if;
  if not hospital.has_duty(p_branch, array[p_duty]) then raise exception 'هذه الموافقة ليست من اختصاصك' using errcode = '42501'; end if;
  if a.made_by = p_me then raise exception 'لا يوافق على الطلب من سجَّله' using errcode = '42501'; end if;
  if exists (select 1 from hospital.approval_steps where approval_id = a.id and by_id = p_me) then raise exception 'لا يجمع شخص واحد بين الموافقتين' using errcode = '42501'; end if;
  select * into s from hospital.approval_steps where approval_id = a.id and duty = p_duty and state = 'waiting' order by step limit 1;
  if not found then raise exception 'تمت هذه الموافقة من قبل'; end if;
  if not p_ok and length(btrim(coalesce(p_note, ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
  update hospital.approval_steps set state = case when p_ok then 'approved' else 'rejected' end, by_id = p_me, at = now(), note = left(btrim(coalesce(p_note, '')), 500) where approval_id = a.id and step = s.step;
  v := case when not p_ok then 'rejected' when exists (select 1 from hospital.approval_steps where approval_id = a.id and state = 'waiting') then 'waiting' else 'approved' end;
  update hospital.approvals set state = v where id = a.id;
  perform hospital.log(p_branch, a.service, p_me, case when p_ok then 'approved' else 'rejected' end, a.object, null, jsonb_build_object('duty', p_duty), p_note);
  return v;
end $$;
-- for a board: {id, state, mine (the caller made it), steps:[{duty, name, state, by, at, note, can}]}. can = the caller may sign this step now
create function hospital.approval_json(p_approval uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', a.id, 'state', a.state, 'mine', a.made_by = public.my_admin_id(), 'steps', (select jsonb_agg(jsonb_build_object('duty', s.duty, 'name', d.name, 'state', s.state, 'by', hospital.who(s.by_id),
      'at', s.at, 'note', s.note, 'can', a.state = 'waiting' and s.state = 'waiting' and a.made_by <> public.my_admin_id() and hospital.has_duty(a.branch_id, array[s.duty])
        and not exists (select 1 from hospital.approval_steps o where o.approval_id = a.id and o.by_id = public.my_admin_id())) order by s.step)
      from hospital.approval_steps s join hospital.duties d on d.code = s.duty where s.approval_id = a.id)) from hospital.approvals a where a.id = p_approval $$;

-- ───────────────────────── notices ─────────────────────────
-- to everybody who has the duty in the branch (and the super admin): hospital.notify(branch, 'security', 'admin_manager', 'بلاغ درجته حرجة', '…', true)
create function hospital.notify(p_branch uuid, p_service text, p_duty text, p_title text, p_body text default '', p_urgent boolean default false) returns void language sql security definer set search_path = pg_catalog, public as $$
  insert into hospital.notices(branch_id, service, duty, title, body, urgent) values (p_branch, p_service, p_duty, p_title, coalesce(p_body, ''), p_urgent) $$;
create function hospital.my_notices(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'service', x.service, 'title', x.title, 'body', x.body, 'urgent', x.urgent, 'at', x.at) order by x.urgent desc, x.id desc), '[]') from (
    select n.* from hospital.notices n join hospital.branch_services b on b.branch_id = n.branch_id and b.service = n.service and b.is_on
     where n.branch_id = p_branch and n.at > now() - interval '7 days' and hospital.has_duty(p_branch, array[n.duty])
       and not exists (select 1 from hospital.notice_seen s where s.notice_id = n.id and s.admin_id = public.my_admin_id()) order by n.urgent desc, n.id desc limit 20) x $$;

-- ───────────────────────── places ─────────────────────────
-- where patients stay: one line per room, or per bed when the bed has no room yet. key = «r:<room>» or «b:<bed>»
create function hospital.stay_places(p_branch uuid) returns table (key text, name text, unit text, sort bigint) language sql stable security definer set search_path = pg_catalog, public as $$
  select x.key, x.name, x.unit, row_number() over (order by x.us, x.bs) from (
    select case when d.room_id is null then 'b:' || d.id else 'r:' || d.room_id end key, coalesce(r.name, d.name) name, u.name unit, min(u.sort) us, min(d.sort) bs
      from inpatient.beds d join inpatient.units u on u.id = d.unit_id left join inpatient.rooms r on r.id = d.room_id
     where d.branch_id = p_branch and d.active and u.counted group by 1, 2, 3) x $$;

-- the head of every board, the same in all services: now, branch, setup mode, me and my duties, this service's settings, places, notices
create function hospital.common(p_branch uuid, p_service text) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('now', now(), 'today', hospital.day(now()), 'branch', jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', b.color), 'setup_mode', b.setup_mode,
    'me', jsonb_build_object('id', public.my_admin_id(), 'name', hospital.who(public.my_admin_id())),
    'duties', (select coalesce(jsonb_object_agg(d.code, hospital.has_duty(p_branch, array[d.code])), '{}') from hospital.duties d where p_service = any(d.services)),
    'settings', (select coalesce(jsonb_object_agg(k.key, hospital.setting(p_branch, k.key)), '{}') from hospital.setting_keys k where k.service = p_service),
    'places', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'kind', p.kind, 'name', p.name) order by p.id), '[]') from hospital.places p where p.branch_id = p_branch and p.active),
    'units', (select coalesce(jsonb_agg(u.name order by u.sort, u.id), '[]') from inpatient.units u where u.branch_id = p_branch),
    'notices', (select coalesce(jsonb_agg(n), '[]') from jsonb_array_elements(hospital.my_notices(p_branch)) n where n->>'service' = p_service))
    from hospital.branches b join clinic_finance.branch_list l on l.id = b.branch_id where b.branch_id = p_branch $$;

-- ───────────────────────── the screens' own functions ─────────────────────────
-- the branches and services the caller may open now. The dashboard asks this and shows the tab only when it is not empty.
create function public.hospital_home() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare super boolean := public.has_role('super_admin');
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', x.branch_id, 'name', x.name_ar, 'color', x.color, 'setup', super, 'services', x.s, 'notices', case when x.ok then hospital.my_notices(x.branch_id) else '[]' end) order by x.sort, x.name_ar), '[]') from (
    select b.branch_id, b.color, l.name_ar, l.sort, public.patient_branch_ok(b.branch_id) ok,
      (select coalesce(jsonb_agg(jsonb_build_object('code', v.code, 'name', v.name) order by v.sort), '[]') from hospital.services v join hospital.branch_services w on w.service = v.code and w.branch_id = b.branch_id and w.is_on
        where hospital.has_duty(b.branch_id, (select array_agg(d.code) from hospital.duties d where v.code = any(d.services)))) s
      from hospital.branches b join clinic_finance.branch_list l on l.id = b.branch_id where b.support_on and public.can_see_branch(b.branch_id)) x where super or x.s <> '[]');
end $$;

create function hospital.admin_board(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select hospital.common(p_branch, '') || jsonb_build_object(
    'services', (select jsonb_agg(jsonb_build_object('code', v.code, 'name', v.name, 'on', coalesce(w.is_on, false)) order by v.sort) from hospital.services v left join hospital.branch_services w on w.service = v.code and w.branch_id = p_branch),
    'duties_all', (select jsonb_agg(jsonb_build_object('code', d.code, 'name', d.name, 'services', d.services, 'people', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', hospital.who(a.admin_id)) order by a.id), '[]')
        from hospital.assignments a where a.branch_id = p_branch and a.duty = d.code and a.ended_at is null)) order by d.sort, d.code) from hospital.duties d),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.name), '[]') from public.admins m where m.active and m.role <> 'ai_assistant'
        and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch))),
    'keys', (select coalesce(jsonb_agg(jsonb_build_object('key', k.key, 'service', k.service, 'label', k.label, 'kind', k.kind, 'unit', k.unit, 'note', k.note, 'required', k.required, 'value', hospital.setting(p_branch, k.key)) order by k.sort, k.key), '[]') from hospital.setting_keys k),
    'places_all', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'kind', p.kind, 'name', p.name, 'active', p.active) order by p.id), '[]') from hospital.places p where p.branch_id = p_branch),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', x.at, 'by', x.by, 'text', x.text) order by x.at desc), '[]') from (
        select * from (select h.at, hospital.who(h.by_id) by, k.label || ': ' || coalesce(h.before #>> '{}', 'بدون') || ' ← ' || coalesce(h.after #>> '{}', 'بدون') text from hospital.setting_history h join hospital.setting_keys k on k.key = h.key where h.branch_id = p_branch
          union all select a.at, hospital.who(a.actor_id), a.reason from hospital.audit a where a.branch_id = p_branch and a.service = 'setup') q order by q.at desc limit 60) x)) $$;
create function public.hospital_admin(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform hospital.admin_access(p_branch); return hospital.admin_board(p_branch); end $$;
create function public.hospital_admin_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := hospital.admin_access(p_branch); v text; n text; pl hospital.places; a hospital.assignments;
begin
  if p_action = 'service' then
    select name into v from hospital.services where code = p->>'service';
    if not found then raise exception 'خدمة غير معروفة'; end if;
    if jsonb_typeof(p->'on') is distinct from 'boolean' then raise exception 'اختر الحالة'; end if;
    insert into hospital.branch_services(branch_id, service, is_on, on_at, changed_by) values (p_branch, p->>'service', (p->>'on')::boolean, case when (p->>'on')::boolean then now() end, me)
      on conflict (branch_id, service) do update set is_on = excluded.is_on, on_at = case when excluded.is_on and not hospital.branch_services.is_on then now() else hospital.branch_services.on_at end, changed_by = me, changed_at = now();
    perform hospital.log(p_branch, 'setup', me, 'service', p->>'service', null, p, case when (p->>'on')::boolean then 'تشغيل: ' else 'إيقاف: ' end || v);
  elsif p_action = 'assign' then
    select name into v from hospital.duties where code = p->>'duty';
    if not found then raise exception 'اختر المهمة'; end if;
    select m.name into n from public.admins m where m.id = nullif(p->>'admin_id', '')::uuid and m.active and m.role <> 'ai_assistant' and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch));
    if not found then raise exception 'اختر شخصًا يعمل في هذا الفرع'; end if;
    if exists (select 1 from hospital.assignments where branch_id = p_branch and duty = p->>'duty' and admin_id = (p->>'admin_id')::uuid and ended_at is null) then raise exception 'المهمة مسجلة لهذا الشخص'; end if;
    insert into hospital.assignments(branch_id, duty, admin_id, given_by) values (p_branch, p->>'duty', (p->>'admin_id')::uuid, me);
    perform hospital.log(p_branch, 'setup', me, 'assign', p->>'duty', null, p, v || ': إضافة ' || n);
  elsif p_action = 'unassign' then
    update hospital.assignments set ended_at = now(), ended_by = me where id = (p->>'id')::bigint and branch_id = p_branch and ended_at is null returning * into a;
    if not found then raise exception 'المهمة انتهت من قبل'; end if;
    perform hospital.log(p_branch, 'setup', me, 'unassign', a.duty, null, p, (select name from hospital.duties where code = a.duty) || ': حذف ' || hospital.who(a.admin_id));
  elsif p_action = 'setting' then perform hospital.set_setting(p_branch, p->>'key', p->'value', me);
  elsif p_action = 'place_add' then
    v := hospital.need(p->>'name', 1, 60, 'اكتب الاسم');
    if exists (select 1 from hospital.places where branch_id = p_branch and kind = p->>'kind' and name = v) then raise exception 'الاسم مسجل من قبل'; end if;
    begin insert into hospital.places(branch_id, kind, name) values (p_branch, p->>'kind', v); exception when check_violation or not_null_violation then raise exception 'اختر النوع'; end;
    perform hospital.log(p_branch, 'setup', me, 'place_add', p->>'kind', null, p, 'إضافة: ' || v);
  elsif p_action = 'place_edit' then
    v := hospital.need(p->>'name', 1, 60, 'اكتب الاسم');
    select * into pl from hospital.places where id = (p->>'id')::int and branch_id = p_branch for update;
    if not found then raise exception 'غير موجود'; end if;
    if jsonb_typeof(p->'active') is distinct from 'boolean' then raise exception 'اختر الحالة'; end if;
    if exists (select 1 from hospital.places where branch_id = p_branch and kind = pl.kind and name = v and id <> pl.id) then raise exception 'الاسم مسجل من قبل'; end if;
    update hospital.places set name = v, active = (p->>'active')::boolean where id = pl.id;
    perform hospital.log(p_branch, 'setup', me, 'place_edit', pl.id::text, to_jsonb(pl), p, 'تعديل: ' || pl.name || case when pl.name <> v then ' ← ' || v else '' end || case when pl.active and not (p->>'active')::boolean then ' · توقف' when not pl.active and (p->>'active')::boolean then ' · عاد للعمل' else '' end);
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital.admin_board(p_branch);
end $$;
create function public.hospital_notice_seen(p_branch uuid, p_id bigint) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare n hospital.notices;
begin
  select * into n from hospital.notices where id = p_id and branch_id = p_branch;
  if not found then raise exception 'الإشعار غير موجود' using errcode = '42501'; end if;
  insert into hospital.notice_seen(notice_id, branch_id, admin_id) values (n.id, p_branch, hospital.access(p_branch, n.service, array[n.duty])) on conflict do nothing;
  return hospital.my_notices(p_branch);
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on all functions in schema hospital from public, anon, authenticated;
-- grant-decision: hospital.has_duty
-- grant-decision: hospital.access
-- grant-decision: hospital.admin_access
-- grant-decision: hospital.log
-- grant-decision: hospital.who
-- grant-decision: hospital.next_no
-- grant-decision: hospital.setting
-- grant-decision: hospital.setting_int
-- grant-decision: hospital.set_setting
-- grant-decision: hospital.file_add
-- grant-decision: hospital.private_open
-- grant-decision: hospital.approval_open
-- grant-decision: hospital.approval_sign
-- grant-decision: hospital.approval_json
-- grant-decision: hospital.notify
-- grant-decision: hospital.my_notices
-- grant-decision: hospital.stay_places
-- grant-decision: hospital.common
-- grant-decision: hospital.admin_board
revoke all on function public.hospital_file(uuid, uuid, text), public.hospital_home(), public.hospital_admin(uuid), public.hospital_admin_act(uuid, text, jsonb), public.hospital_notice_seen(uuid, bigint) from public, anon;
grant execute on function public.hospital_file(uuid, uuid, text), public.hospital_home(), public.hospital_admin(uuid), public.hospital_admin_act(uuid, text, jsonb), public.hospital_notice_seen(uuid, bigint) to authenticated;

-- grant-decision: public.hospital_file
-- grant-decision: public.hospital_home
-- grant-decision: public.hospital_admin
-- grant-decision: public.hospital_admin_act
-- grant-decision: public.hospital_notice_seen

-- the first hospital: its row, switched OFF
insert into hospital.branches(branch_id, support_on, color) values ('b0000000-0000-4000-8000-000000000002', false, '#026A71');

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
insert into dry(step, ok, actual) select 'nothing outside the hospital schema changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
insert into dry(step, ok, actual) select 'every table: row security, the wall, no client right', bool_and(c.relrowsecurity and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')
    and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') and not has_table_privilege('anon', c.oid, 'select,insert,update,delete')), count(*)::text from pg_class c where c.relnamespace = 'hospital'::regnamespace and c.relkind = 'r';
insert into dry(step, ok, actual) select 'inside functions closed to clients, the doors closed to visitors', bool_and(case when n.nspname = 'hospital' then not has_function_privilege('authenticated', p.oid, 'execute') else has_function_privilege('authenticated', p.oid, 'execute') end
    and not has_function_privilege('anon', p.oid, 'execute')), count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'hospital' or p.proname like 'hospital\_%';
insert into dry(step, ok, actual) select 'every branch is still switched off', not bool_or(support_on), count(*)::text from hospital.branches;
create temp table tp(n int primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
insert into tp(n) select generate_series(1, 5);
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'hs-' || n || left(u::text, 8) || '@invalid.test', now(), now() from tp;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || n, 'hs-' || n || left(u::text, 8) || '@invalid.test', 'reception', true from tp;
insert into public.admin_branches(admin_id, branch_id) select a, 'b0000000-0000-4000-8000-000000000002' from tp where n <> 5 on conflict do nothing;   -- 5 stays a clinic account
create function pg_temp.me(p int) returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub', (select u from tp where n = p)::text, true), set_config('request.jwt.claims', jsonb_build_object('sub', (select u from tp where n = p), 'role', 'authenticated')::text, true), set_config('ssmpd.ro', '', true); end $$;
create function pg_temp.duty(p int, d text) returns void language sql as $$ insert into hospital.assignments(branch_id, duty, admin_id, given_by) select 'b0000000-0000-4000-8000-000000000002', d, a, a from tp where n = p $$;
-- runs a call that must be refused; '' = refused as it should be
create function pg_temp.refused(p_sql text, p_state text default '42501') returns text language plpgsql as $$ begin execute p_sql; return 'accepted'; exception when others then return case when sqlstate = p_state then '' else sqlstate || ' ' || sqlerrm end; end $$;
do $$
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; m text := ''; i int; f uuid; r jsonb;
begin
  for i in 1..5 loop perform pg_temp.me(i); m := m || (public.hospital_home() <> '[]')::int; end loop;
  insert into dry(step, ok, actual) values ('off: nobody has a hospital screen', m = '00000', m);
  insert into hospital.services values ('trial', 'خدمة تجريبية', 1); insert into hospital.duties values ('worker', 'عامل', '{trial}', 1), ('id_viewer', 'المصرح له', '{trial}', 2);
  update hospital.branches set support_on = true; insert into hospital.branch_services(branch_id, service, is_on) values (z, 'trial', true); perform pg_temp.duty(1, 'worker'), pg_temp.duty(2, 'id_viewer');
  perform pg_temp.me(1); insert into dry(step, ok, actual) values ('a person with a duty sees his service', jsonb_array_length(public.hospital_home()) = 1, null);
  f := hospital.file_add(z, 'trial', 'id', 'تجربة', jsonb_build_object('mime', 'image/jpeg', 'b64', encode('\xffd8ffe0'::bytea || decode(repeat('07', 300), 'hex'), 'base64')), (select a from tp where n = 1));
  insert into dry(step, ok, actual) select 'an identity picture is refused without the duty', x = '', x from pg_temp.refused(format('select public.hospital_file(%L, %L, %L)', z, f, 'مطابقة الهوية')) x;
  perform pg_temp.me(2); r := public.hospital_file(z, f, 'مطابقة الهوية'); insert into dry(step, ok, actual) select 'opened with a reason, and written down', r->>'mime' = 'image/jpeg' and count(*) = 1, count(*)::text from hospital.private_views where object = f::text;
  perform pg_temp.me(5); insert into dry(step, ok, actual) select 'a clinic account is refused', x = '', x from pg_temp.refused(format('select public.hospital_admin(%L)', z)) x;
  delete from hospital.private_views; delete from hospital.files; delete from hospital.assignments; delete from hospital.branch_services; delete from hospital.duties; delete from hospital.services;
end $$;
-- the way back
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.branches where not setup_mode) then raise exception 'فيه فرع خرج من وضع التجهيز: احفظ بياناته الأول'; end if;
  if exists (select 1 from hospital.services) then raise exception 'ارجع عن ملفات الخدمات الأول'; end if;
end $$;
drop function public.hospital_file(uuid, uuid, text), public.hospital_home(), public.hospital_admin(uuid), public.hospital_admin_act(uuid, text, jsonb), public.hospital_notice_seen(uuid, bigint);
drop schema hospital cascade;
notify pgrst, 'reload schema';
insert into dry(step, ok, actual) select 'after the way back nothing else changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
select n, step "check", ok, actual detail from dry order by ok nulls first, n;
rollback;
