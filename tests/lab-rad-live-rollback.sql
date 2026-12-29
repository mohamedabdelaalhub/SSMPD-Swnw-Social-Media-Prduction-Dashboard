-- What this does: a dry run of the laboratory and radiology module (every 202612303…_lab_rad_*.sql, in order) on the live server. It creates the module, switches it on for the first
-- hospital INSIDE this transaction, tries it with invented accounts and invented patients, runs every rollback, and compares everything outside the module before and after.
-- ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified. Run as postgres, before any part is applied. No real patient or account is read out.
-- Output: ONE table n | check | ok | detail, failures first. tests/lab-rad-live-sql.cjs fails when a body here differs from its file, and runs this file on PGlite.
begin;
savepoint lab_rad_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select (select md5(string_agg(x, '|' order by x)) from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'lab_rad') and n.nspname !~ '^pg_' and p.proname not like 'lab\_rad%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'lab_rad') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'lab_rad'
    union all select 'p' || p.polrelid::regclass::text || p.polname || coalesce(pg_get_expr(p.polqual, p.polrelid), '') || coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') from pg_policy p) q) h;
create function pg_temp.me(u uuid) returns void language sql as $$ select set_config('request.jwt.claim.sub', coalesce(u::text, ''), true), set_config('request.jwt.claims', case when u is null then '' else jsonb_build_object('sub', u, 'role', 'authenticated')::text end, true), set_config('ssmpd.ro', '', true) $$;
create function pg_temp.refused(q text, words text default null) returns boolean language plpgsql as $$ begin execute q; return false; exception when others then return case when words is null then sqlstate = '42501' else sqlerrm like '%' || words || '%' end; end $$;
create temp table who(k text primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
create temp table keep(k text primary key, v text);
-- ═════ 20261230300000_lab_rad_samples.sql
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regnamespace('lab_rad') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.my_admin_id()') is null or to_regprocedure('public.has_role(text)') is null or to_regprocedure('public.can_see_branch(uuid)') is null
     or to_regprocedure('public.patient_branch_ok(uuid)') is null or to_regclass('public.branch_settings') is null or to_regclass('public.admin_branches') is null
     or to_regclass('public.patient_lab_requests') is null or to_regclass('public.patient_radiology_requests') is null
    then raise exception 'مكونات الفروع أو طلبات التحاليل والأشعة غير موجودة'; end if;
  if not exists (select 1 from public.branch_settings where branch_id = 'b0000000-0000-4000-8000-000000000002' and doc_prefix = 'ZM' and not is_default) then raise exception 'فرع زمزم غير موجود'; end if;
end $$;

create schema lab_rad;
revoke all on schema lab_rad from public, anon, authenticated;

-- ───────────────────────── tables ─────────────────────────
create table lab_rad.settings (
  branch_id uuid primary key references public.inventory_branches(id),
  enabled boolean not null default false,                                      -- THE switch, set by a migration only
  color text check (color ~ '^#[0-9A-Fa-f]{6}$'),
  setup_mode boolean not null default true,
  lab_on boolean not null default false, radiology_on boolean not null default false, quality_on boolean not null default false,
  devices_on boolean not null default false, supplies_on boolean not null default false,
  next_sample integer not null default 1 check (next_sample > 0),
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now()
);
create table lab_rad.staff (
  branch_id uuid not null references lab_rad.settings(branch_id), admin_id uuid not null references public.admins(id),
  duty text not null check (duty in ('lab_tech', 'lab_manager', 'lab_deputy', 'rad_tech', 'rad_doctor', 'device_officer', 'storekeeper')),
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(), primary key (branch_id, admin_id, duty)
);
create table lab_rad.tests (
  id integer generated always as identity primary key, branch_id uuid not null references lab_rad.settings(branch_id),
  kind text not null check (kind in ('lab', 'xray', 'sonar', 'doppler', 'echo')),
  lab_unit text check (lab_unit in ('chemistry', 'hematology', 'hormones', 'microbiology', 'other')),
  name text not null check (length(btrim(name)) between 2 and 120), code text not null check (length(btrim(code)) between 1 and 30),
  tube text not null default '' check (length(tube) <= 60),
  request_names text[] not null default '{}',                                   -- how the doctor's form writes it: a request finds the test by these words only
  active boolean not null default true, sort integer not null default 50,
  check ((kind = 'lab') = (lab_unit is not null)), unique (branch_id, code), unique (id, branch_id)
);
create table lab_rad.devices (
  id integer generated always as identity primary key, branch_id uuid not null references lab_rad.settings(branch_id),
  area text not null check (area in ('lab', 'xray', 'sonar', 'doppler', 'echo', 'fridge')),
  lab_unit text check (lab_unit in ('chemistry', 'hematology', 'hormones', 'microbiology', 'other')),
  name text not null check (length(btrim(name)) between 2 and 120), active boolean not null default true, sort integer not null default 50,
  unique (branch_id, name), unique (id, branch_id)
);
create table lab_rad.orders (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references lab_rad.settings(branch_id),
  patient_id uuid not null references public.patients(id), test_id integer not null,
  source text not null check (source in ('clinics', 'inpatient', 'emergency')), priority text not null default 'normal' check (priority in ('normal', 'emergency', 'inpatient')),
  doctor text not null default '' check (length(doctor) <= 120), payer text not null check (payer in ('cash', 'insurance', 'entity')),
  age_value integer check (age_value between 0 and 1500), age_unit text check (age_unit in ('day', 'month', 'year')), sex text check (sex in ('male', 'female')),   -- as they are on this day
  request_id uuid, note text not null default '' check (length(note) <= 500),
  route text not null default 'inside' check (route in ('inside', 'outside')),  -- fixed when the order is made (part 6)
  status text not null default 'waiting' check (status in ('waiting', 'collected', 'rejected', 'received', 'entered', 'approved', 'started', 'ended', 'reported', 'closed')),
  close_reason text not null default '' check (length(close_reason) <= 500),
  is_test boolean not null, created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  check ((age_value is null) = (age_unit is null)), check (status <> 'closed' or length(btrim(close_reason)) >= 3), unique (id, branch_id),
  foreign key (test_id, branch_id) references lab_rad.tests(id, branch_id)
);
create index orders_open on lab_rad.orders(branch_id, status, created_at);
create index orders_patient on lab_rad.orders(patient_id);
create table lab_rad.samples (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, order_id uuid not null, attempt integer not null check (attempt > 0),
  code text not null, collected_by uuid not null references public.admins(id), collected_at timestamptz not null default now(),
  received_by uuid references public.admins(id), received_at timestamptz check (received_at >= collected_at),
  rejected_by uuid references public.admins(id), rejected_at timestamptz check (rejected_at >= collected_at),
  reject_reason text check (reject_reason in ('hemolyzed', 'insufficient', 'label', 'other')), reject_note text not null default '' check (length(reject_note) <= 500), redo boolean,
  check ((rejected_at is null) = (reject_reason is null)), check ((rejected_at is null) = (redo is null)), check (reject_reason is distinct from 'other' or length(btrim(reject_note)) >= 3),
  unique (order_id, attempt), unique (branch_id, code), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create unique index samples_one_good on lab_rad.samples(order_id) where rejected_at is null;
create table lab_rad.requests_seen (                                            -- a doctor's request is taken once, or set aside with a reason
  kind text not null check (kind in ('lab', 'radiology')), request_id uuid not null, branch_id uuid not null references lab_rad.settings(branch_id),
  taken boolean not null, note text not null default '' check (length(note) <= 500), seen_by uuid not null references public.admins(id), seen_at timestamptz not null default now(),
  check (taken or length(btrim(note)) >= 3), primary key (kind, request_id)
);
create table lab_rad.audit (
  id bigint generated always as identity primary key, branch_id uuid not null references lab_rad.settings(branch_id), at timestamptz not null default now(),
  actor_id uuid not null references public.admins(id), action text not null, object_id text not null, before jsonb, after jsonb, reason text not null default ''
);
create index audit_recent on lab_rad.audit(branch_id, id desc);

alter table lab_rad.settings enable row level security;
alter table lab_rad.staff enable row level security;
alter table lab_rad.tests enable row level security;
alter table lab_rad.devices enable row level security;
alter table lab_rad.orders enable row level security;
alter table lab_rad.samples enable row level security;
alter table lab_rad.requests_seen enable row level security;
alter table lab_rad.audit enable row level security;
revoke all on lab_rad.settings, lab_rad.staff, lab_rad.tests, lab_rad.devices, lab_rad.orders, lab_rad.samples, lab_rad.requests_seen, lab_rad.audit from public, anon, authenticated;

-- ───────────────────────── who ─────────────────────────
create function lab_rad.may(p_branch uuid, p_action text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select case p_action
    when 'view' then public.has_role('super_admin') or public.has_role('general_manager') or exists (select 1 from lab_rad.staff where branch_id = p_branch and admin_id = public.my_admin_id())
    when 'setup' then public.has_role('super_admin')
    else (p_action = 'tests' and public.has_role('super_admin')) or exists (select 1 from lab_rad.staff s where s.branch_id = p_branch and s.admin_id = public.my_admin_id() and s.duty = any (case p_action
      when 'order' then array['lab_tech', 'lab_manager', 'rad_tech', 'rad_doctor']
      when 'sample' then array['lab_tech', 'lab_manager']
      when 'result' then array['lab_tech', 'lab_manager']
      when 'sign' then array['lab_manager', 'lab_deputy']                      -- the second signature: the lab manager, or his deputy on duty at night
      when 'approve' then array['lab_manager']                                 -- ranges and critical limits
      when 'exam' then array['rad_tech', 'rad_doctor']
      when 'report' then array['rad_doctor']                                   -- writing, approving and the ready texts
      when 'tests' then array['lab_manager', 'rad_doctor']
      when 'quality' then array['lab_tech', 'lab_manager']
      when 'device' then array['device_officer', 'lab_manager', 'rad_doctor']
      when 'supply' then array['storekeeper', 'lab_manager', 'rad_doctor']
      else array[]::text[] end)) end $$;
create function lab_rad.access(p_branch uuid, p_action text, p_part text default null) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s jsonb;
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  select to_jsonb(x) into s from lab_rad.settings x where branch_id = p_branch and enabled;
  if s is null or not public.can_see_branch(p_branch) then raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  if not lab_rad.may(p_branch, p_action) then raise exception 'ليس لديك صلاحية على هذه الخطوة' using errcode = '42501'; end if;
  if not public.patient_branch_ok(p_branch) then raise exception 'اختر الفرع من «الفرع» أعلى الشاشة' using errcode = '42501'; end if;
  if p_part is not null and not coalesce((s->>p_part)::boolean, false) then raise exception 'هذا الجزء لم يُفتح في هذا الفرع' using errcode = '42501'; end if;
  return me;
end $$;
create function lab_rad.log(p_branch uuid, p_actor uuid, p_action text, p_object text, p_before jsonb, p_after jsonb, p_reason text default '') returns void
language sql security definer set search_path = pg_catalog, public as $$
  insert into lab_rad.audit(branch_id, actor_id, action, object_id, before, after, reason) values (p_branch, p_actor, p_action, p_object, p_before, p_after, coalesce(p_reason, '')) $$;
create function lab_rad.who(p uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$ select name from public.admins where id = p $$;
-- a number the person typed: digits only, else the given words
create function lab_rad.num(p text, p_words text) returns numeric language plpgsql immutable set search_path = pg_catalog as $$
begin
  if btrim(coalesce(p, '')) = '' then return null; end if;
  if btrim(p) !~ '^-?\d{1,9}(\.\d{1,6})?$' then raise exception '%', p_words; end if;
  return btrim(p)::numeric;
end $$;
create function lab_rad.day_start() returns timestamptz language sql stable set search_path = pg_catalog as $$ select date_trunc('day', now() at time zone 'Africa/Cairo') at time zone 'Africa/Cairo' $$;

create function lab_rad.order_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if (select branch_id from public.patients where id = new.patient_id) is distinct from new.branch_id then raise exception 'المريض ليس من أرشيف هذا الفرع' using errcode = '42501'; end if;
  return new;
end $$;
create trigger order_guard before insert or update of patient_id, branch_id on lab_rad.orders for each row execute function lab_rad.order_guard();

-- ───────────────────────── payment: THE check point ─────────────────────────
-- «السداد قبل الفحص» is another draft. When it is approved, only this function changes: it asks that draft about the order and answers {asked: true, ok, words}.
-- It is read before a sample is drawn and before an exam starts, and its words show in the lists. Today: not asked, nothing is stopped, and no screen says «paid».
create function lab_rad.pay_check(p_order uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$ select '{"asked": false}'::jsonb $$;
create function lab_rad.pay_gate(p_order uuid) returns void language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c jsonb := lab_rad.pay_check(p_order);
begin if (c->>'asked')::boolean and not coalesce((c->>'ok')::boolean, false) then raise exception '%', coalesce(c->>'words', 'الفحص غير مسدد'); end if; end $$;
-- where a new order goes: this lab, or the outside one (part 6 replaces it)
create function lab_rad.route(p_branch uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$ select 'inside'::text $$;

-- ───────────────────────── reading ─────────────────────────
create function lab_rad.base(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('now', now(), 'me', public.my_admin_id(), 'branch', jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', s.color), 'setup_mode', s.setup_mode,
    'parts', (select jsonb_object_agg(k, v) from jsonb_each(to_jsonb(s)) e(k, v) where k like '%\_on'),
    'can', (select jsonb_object_agg(a, lab_rad.may(p_branch, a)) from unnest(array['setup', 'order', 'sample', 'result', 'sign', 'approve', 'exam', 'report', 'tests', 'quality', 'device', 'supply']) a))
  from lab_rad.settings s join clinic_finance.branch_list l on l.id = s.branch_id where s.branch_id = p_branch $$;
create function lab_rad.tests_json(p_branch uuid, p_all boolean) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'lab_unit', lab_unit, 'name', name, 'code', code, 'tube', tube, 'request_names', request_names, 'active', active) order by sort, name), '[]')
    from lab_rad.tests where branch_id = p_branch and (p_all or active) $$;
create function lab_rad.order_json(o lab_rad.orders) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', o.id, 'patient_id', o.patient_id, 'patient', p.full_name, 'file_no', p.patient_code, 'test', t.name, 'test_id', t.id, 'code', t.code, 'kind', t.kind, 'lab_unit', t.lab_unit, 'tube', t.tube,
    'source', o.source, 'priority', o.priority, 'doctor', o.doctor, 'payer', o.payer, 'age_value', o.age_value, 'age_unit', o.age_unit, 'sex', o.sex, 'note', o.note, 'route', o.route, 'status', o.status, 'at', o.created_at,
    'pay', lab_rad.pay_check(o.id))
  from public.patients p, lab_rad.tests t where p.id = o.patient_id and p.branch_id = o.branch_id and t.id = o.test_id $$;
create function lab_rad.sample_json(p_order uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('code', code, 'attempt', attempt, 'collected_at', collected_at, 'collected_by', lab_rad.who(collected_by), 'received_at', received_at, 'received_by', lab_rad.who(received_by),
    'rejected_at', rejected_at, 'reject_reason', reject_reason, 'reject_note', reject_note, 'redo', redo) from lab_rad.samples where order_id = p_order order by attempt desc limit 1 $$;
-- the doctors' requests of this branch that nobody has taken yet
create function lab_rad.requests_json(p_branch uuid, p_kind text) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'patient_id', p.id, 'patient', p.full_name, 'file_no', p.patient_code, 'age', p.age, 'sex', p.gender, 'doctor', r.doctor_name, 'diagnosis', r.diagnosis,
      'labels', r.labels, 'others', r.others_text, 'at', r.created_at) order by r.created_at), '[]')
    from (select id, patient_id, doctor_name, diagnosis, tests labels, others_text, created_at from public.patient_lab_requests where p_kind = 'lab' and created_at > now() - interval '14 days'
          union all select id, patient_id, doctor_name, diagnosis, items, others_text, created_at from public.patient_radiology_requests where p_kind = 'radiology' and created_at > now() - interval '14 days') r
    join public.patients p on p.id = r.patient_id and p.branch_id = p_branch
   where not exists (select 1 from lab_rad.requests_seen s where s.kind = p_kind and s.request_id = r.id) $$;
create function lab_rad.samples_view(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select lab_rad.base(p_branch) || jsonb_build_object('tests', lab_rad.tests_json(p_branch, false), 'requests', lab_rad.requests_json(p_branch, 'lab'),
    'orders', (select coalesce(jsonb_agg(lab_rad.order_json(o) || jsonb_build_object('sample', lab_rad.sample_json(o.id)) order by (o.status not in ('waiting', 'collected', 'rejected')), (o.priority <> 'emergency'), o.created_at), '[]')
      from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id
     where o.branch_id = p_branch and t.kind = 'lab' and (o.status in ('waiting', 'collected', 'rejected')
       or (o.status in ('received', 'entered', 'approved') and exists (select 1 from lab_rad.samples s where s.order_id = o.id and s.received_at >= lab_rad.day_start())))),
    'today', (select jsonb_build_object('drawn', count(*), 'rejected', count(*) filter (where rejected_at is not null)) from lab_rad.samples where branch_id = p_branch and collected_at >= lab_rad.day_start())) $$;

create function public.lab_rad_branches() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name_ar) order by l.sort, l.name_ar), '[]') from lab_rad.settings s join clinic_finance.branch_list l on l.id = s.branch_id
    where s.enabled and public.can_see_branch(s.branch_id) and lab_rad.may(s.branch_id, 'view'));
end $$;
create function public.lab_rad_home(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view'); return lab_rad.base(p_branch); end $$;
create function public.lab_rad_samples(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view', 'lab_on'); return lab_rad.samples_view(p_branch); end $$;
create function public.lab_rad_patients(p_branch uuid, p_q text) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare q text := replace(replace(replace(btrim(coalesce(p_q, '')), '\', '\\'), '%', '\%'), '_', '\_');
begin
  perform lab_rad.access(p_branch, 'order');
  if length(q) < 2 then return '[]'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.full_name, 'file_no', x.patient_code, 'age', x.age, 'sex', x.gender) order by x.full_name), '[]') from (
    select * from public.patients p where p.branch_id = p_branch and p.status = 'active' and (p.full_name ilike '%' || q || '%' or p.patient_code ilike '%' || q || '%') order by p.full_name limit 20) x);
end $$;
create function public.lab_rad_log(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform lab_rad.access(p_branch, 'view');
  return (select coalesce(jsonb_agg(jsonb_build_object('at', a.at, 'by', lab_rad.who(a.actor_id), 'action', a.action, 'before', a.before, 'after', a.after, 'reason', a.reason) order by a.id desc), '[]')
    from (select * from lab_rad.audit where branch_id = p_branch order by id desc limit 100) a);
end $$;

-- ───────────────────────── orders and samples ─────────────────────────
-- p_kinds: which tests this screen may order. Returns the new orders
create function lab_rad.make_orders(p_branch uuid, me uuid, p jsonb, p_kinds text[]) returns uuid[] language plpgsql security definer set search_path = pg_catalog, public as $$
declare ids integer[]; pat public.patients; v integer; v_id uuid; made uuid[] := '{}'; v_age integer; v_unit text; v_sex text; r record; v_req uuid := nullif(p->>'request_id', '')::uuid; v_kind text; labels jsonb;
begin
  if jsonb_typeof(p->'test_ids') is distinct from 'array' or jsonb_array_length(p->'test_ids') not between 1 and 40 then raise exception 'اختر الفحص'; end if;
  select array_agg(distinct x::integer) into ids from jsonb_array_elements_text(p->'test_ids') x;
  if v_req is not null then
    v_kind := case when 'lab' = any(p_kinds) then 'lab' else 'radiology' end;
    if not exists (select 1 from jsonb_array_elements(lab_rad.requests_json(p_branch, v_kind)) q where q->>'id' = v_req::text and q->>'patient_id' = p->>'patient_id') then raise exception 'الطلب أُخذ من قبل أو غير موجود'; end if;
    insert into lab_rad.requests_seen(kind, request_id, branch_id, taken, note, seen_by) values (v_kind, v_req, p_branch, true, left(btrim(coalesce(p->>'not_done', '')), 500), me);
  end if;
  select * into pat from public.patients where id = nullif(p->>'patient_id', '')::uuid and branch_id = p_branch;
  if not found then raise exception 'اختر المريض'; end if;
  if coalesce(p->>'source', '') not in ('clinics', 'inpatient', 'emergency') then raise exception 'اختر المصدر'; end if;
  if coalesce(p->>'payer', '') not in ('cash', 'insurance', 'entity') then raise exception 'اختر نوع الدفع'; end if;
  v_age := lab_rad.num(p->>'age_value', 'اكتب السن بالأرقام')::integer; v_unit := nullif(p->>'age_unit', ''); v_sex := nullif(p->>'sex', '');
  if v_age is null then v_unit := null; elsif v_unit is null or v_unit not in ('day', 'month', 'year') then raise exception 'اختر وحدة السن'; end if;
  for r in select t.* from unnest(ids) i left join lab_rad.tests t on t.id = i and t.branch_id = p_branch and t.active and t.kind = any(p_kinds) order by t.sort, t.name loop
    if r.id is null then raise exception 'الفحص غير موجود في هذا الفرع'; end if;
    if exists (select 1 from lab_rad.orders where patient_id = pat.id and test_id = r.id and status = 'waiting') then raise exception '% مطلوب لهذا المريض بالفعل ولم يُنفَّذ بعد', r.name; end if;
    insert into lab_rad.orders(branch_id, patient_id, test_id, source, priority, doctor, payer, age_value, age_unit, sex, request_id, note, route, is_test, created_by)
      values (p_branch, pat.id, r.id, p->>'source', case p->>'source' when 'emergency' then 'emergency' when 'inpatient' then 'inpatient' else 'normal' end, left(btrim(coalesce(p->>'doctor', '')), 120), p->>'payer',
        v_age, v_unit, v_sex, v_req, left(btrim(coalesce(p->>'note', '')), 500), case when r.kind = 'lab' then lab_rad.route(p_branch) else 'inside' end, (select setup_mode from lab_rad.settings where branch_id = p_branch), me) returning id into v_id;
    made := made || v_id;
  end loop;
  perform lab_rad.log(p_branch, me, 'ordered', made[1]::text, null, jsonb_build_object('patient', pat.patient_code, 'tests', (select jsonb_agg(name order by name) from lab_rad.tests where id = any(ids)), 'request', v_req, 'not_done', nullif(btrim(coalesce(p->>'not_done', '')), '')));
  return made;
end $$;
create function lab_rad.set_aside(p_branch uuid, me uuid, p jsonb, p_kind text) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب السبب'; end if;
  if not exists (select 1 from jsonb_array_elements(lab_rad.requests_json(p_branch, p_kind)) q where q->>'id' = p->>'request_id') then raise exception 'الطلب أُخذ من قبل أو غير موجود'; end if;
  insert into lab_rad.requests_seen(kind, request_id, branch_id, taken, note, seen_by) values (p_kind, (p->>'request_id')::uuid, p_branch, false, left(btrim(p->>'reason'), 500), me);
  perform lab_rad.log(p_branch, me, 'request_aside', p->>'request_id', null, null, p->>'reason');
end $$;
create function lab_rad.close_order(p_branch uuid, me uuid, p jsonb, p_kinds text[], p_states text[]) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare o lab_rad.orders;
begin
  select x.* into o from lab_rad.orders x join lab_rad.tests t on t.id = x.test_id where x.id = nullif(p->>'id', '')::uuid and x.branch_id = p_branch and t.kind = any(p_kinds) for update of x;
  if not found then raise exception 'الطلب غير موجود'; end if;
  if o.status <> all(p_states) then raise exception 'لا يمكن إلغاء الطلب بعد تنفيذه'; end if;
  if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب الإلغاء'; end if;
  update lab_rad.orders set status = 'closed', close_reason = left(btrim(p->>'reason'), 500) where id = o.id;
  perform lab_rad.log(p_branch, me, 'order_closed', o.id::text, jsonb_build_object('status', o.status), null, p->>'reason');
end $$;
create function public.lab_rad_sample_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; o lab_rad.orders; s lab_rad.samples; n integer; v_code text;
begin
  me := lab_rad.access(p_branch, case when p_action in ('order', 'aside') then 'order' else 'sample' end, 'lab_on'); p := coalesce(p, '{}');
  if p_action = 'order' then perform lab_rad.make_orders(p_branch, me, p, array['lab']);
  elsif p_action = 'aside' then perform lab_rad.set_aside(p_branch, me, p, 'lab');
  elsif p_action = 'close' then perform lab_rad.close_order(p_branch, me, p, array['lab'], array['waiting', 'rejected']);
  elsif p_action in ('collect', 'receive', 'reject') then
    select x.* into o from lab_rad.orders x join lab_rad.tests t on t.id = x.test_id where x.id = nullif(p->>'id', '')::uuid and x.branch_id = p_branch and t.kind = 'lab' for update of x;
    if not found then raise exception 'الطلب غير موجود'; end if;
    if p_action = 'collect' then
      if o.status not in ('waiting', 'rejected') then raise exception 'سُحبت العينة من قبل'; end if;
      perform lab_rad.pay_gate(o.id);
      update lab_rad.settings set next_sample = next_sample + 1 where branch_id = p_branch returning next_sample - 1 into n;
      select coalesce(nullif(doc_prefix, ''), 'L') || '-S' || lpad(n::text, 6, '0') into v_code from public.branch_settings where branch_id = p_branch;
      insert into lab_rad.samples(branch_id, order_id, attempt, code, collected_by) select p_branch, o.id, 1 + count(*), v_code, me from lab_rad.samples where order_id = o.id;
      update lab_rad.orders set status = 'collected' where id = o.id;
      perform lab_rad.log(p_branch, me, 'collected', o.id::text, null, jsonb_build_object('sample', v_code));
    else
      select * into s from lab_rad.samples where order_id = o.id and rejected_at is null;
      if not found then raise exception 'لا توجد عينة مسحوبة'; end if;
      if p_action = 'receive' then
        if o.route = 'outside' then raise exception 'هذه العينة تُرسل إلى المعمل الخارجي'; end if;
        if o.status <> 'collected' then raise exception 'استُلمت العينة من قبل'; end if;
        if p->>'code' is distinct from s.code then raise exception 'رقم العينة لا يطابق الملصق'; end if;
        update lab_rad.samples set received_by = me, received_at = now() where id = s.id; update lab_rad.orders set status = 'received' where id = o.id;
        perform lab_rad.log(p_branch, me, 'received', o.id::text, null, jsonb_build_object('sample', s.code));
      else
        if o.status not in ('collected', 'received') then raise exception 'لا تُرفض العينة بعد إدخال النتيجة'; end if;
        if coalesce(p->>'reason', '') not in ('hemolyzed', 'insufficient', 'label', 'other') then raise exception 'اختر سبب الرفض'; end if;
        if p->>'reason' = 'other' and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
        if jsonb_typeof(p->'redo') is distinct from 'boolean' then raise exception 'اختر إذا كان مطلوبًا إعادة السحب'; end if;
        update lab_rad.samples set rejected_by = me, rejected_at = now(), reject_reason = p->>'reason', reject_note = left(btrim(coalesce(p->>'note', '')), 500), redo = (p->>'redo')::boolean where id = s.id;
        if (p->>'redo')::boolean then update lab_rad.orders set status = 'rejected' where id = o.id;
        else update lab_rad.orders set status = 'closed', close_reason = 'رُفضت العينة دون طلب إعادة السحب' where id = o.id; end if;
        perform lab_rad.log(p_branch, me, 'sample_rejected', o.id::text, jsonb_build_object('sample', s.code), jsonb_build_object('reason', p->>'reason', 'redo', p->'redo'), p->>'note');
      end if;
    end if;
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.samples_view(p_branch);
end $$;

-- ───────────────────────── setting up ─────────────────────────
create function lab_rad.setup_view(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select lab_rad.base(p_branch) || jsonb_build_object('tests', lab_rad.tests_json(p_branch, true),
    'devices', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'area', area, 'lab_unit', lab_unit, 'name', name, 'active', active) order by sort, name), '[]') from lab_rad.devices where branch_id = p_branch),
    'staff', (select coalesce(jsonb_agg(jsonb_build_object('admin_id', s.admin_id, 'name', a.name, 'duty', s.duty, 'active', a.active) order by s.duty, a.name), '[]') from lab_rad.staff s join public.admins a on a.id = s.admin_id where s.branch_id = p_branch),
    'people', case when lab_rad.may(p_branch, 'setup') then (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name) order by a.name), '[]') from public.admins a
      where a.active and (a.role = 'super_admin' or exists (select 1 from public.admin_branches b where b.admin_id = a.id and b.branch_id = p_branch))) else '[]' end) $$;
create function public.lab_rad_setup(p_branch uuid, p_action text default 'view', p jsonb default '{}') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; t lab_rad.tests; d lab_rad.devices; was jsonb; k text; v_names text[]; v_id integer := nullif(p->>'id', '')::integer;
begin
  me := lab_rad.access(p_branch, case p_action when 'view' then 'view' when 'test' then 'tests' when 'device' then 'tests' else 'setup' end); p := coalesce(p, '{}');
  if p_action = 'view' then null;
  elsif p_action = 'part' then
    k := p->>'part'; if k is null or k not in ('lab_on', 'radiology_on', 'quality_on', 'devices_on', 'supplies_on') or jsonb_typeof(p->'on') is distinct from 'boolean' then raise exception 'اختر الجزء'; end if;
    execute format('update lab_rad.settings set %I = $1, updated_by = $2, updated_at = now() where branch_id = $3', k) using (p->>'on')::boolean, me, p_branch;
    perform lab_rad.log(p_branch, me, 'part', k, null, jsonb_build_object('part', k, 'on', p->'on'));
  elsif p_action = 'staff_add' then
    if coalesce(p->>'duty', '') not in ('lab_tech', 'lab_manager', 'lab_deputy', 'rad_tech', 'rad_doctor', 'device_officer', 'storekeeper') then raise exception 'اختر الدور'; end if;
    if not exists (select 1 from jsonb_array_elements(lab_rad.setup_view(p_branch)->'people') x where x->>'id' = p->>'admin_id') then raise exception 'اختر موظفًا له هذا الفرع'; end if;
    insert into lab_rad.staff(branch_id, admin_id, duty, added_by) values (p_branch, (p->>'admin_id')::uuid, p->>'duty', me) on conflict do nothing;
    if found then perform lab_rad.log(p_branch, me, 'staff_add', p->>'admin_id', null, jsonb_build_object('name', lab_rad.who((p->>'admin_id')::uuid), 'duty', p->>'duty')); end if;
  elsif p_action = 'staff_remove' then
    delete from lab_rad.staff where branch_id = p_branch and admin_id = nullif(p->>'admin_id', '')::uuid and duty = p->>'duty';
    if not found then raise exception 'الموظف غير موجود في القائمة'; end if;
    perform lab_rad.log(p_branch, me, 'staff_remove', p->>'admin_id', jsonb_build_object('name', lab_rad.who((p->>'admin_id')::uuid), 'duty', p->>'duty'), null);
  elsif p_action = 'test' then
    if length(btrim(coalesce(p->>'name', ''))) < 2 then raise exception 'اكتب اسم الفحص'; end if;
    if btrim(coalesce(p->>'code', '')) = '' then raise exception 'اكتب كود الفحص'; end if;
    if coalesce(p->>'kind', '') not in ('lab', 'xray', 'sonar', 'doppler', 'echo') then raise exception 'اختر نوع الفحص'; end if;
    if p->>'kind' = 'lab' and coalesce(p->>'lab_unit', '') not in ('chemistry', 'hematology', 'hormones', 'microbiology', 'other') then raise exception 'اختر وحدة المعمل'; end if;
    select coalesce(array_agg(distinct btrim(x)), '{}') into v_names from regexp_split_to_table(coalesce(p->>'request_names', ''), E'\n') x where btrim(x) <> '';
    begin
      if v_id is null then
        insert into lab_rad.tests(branch_id, kind, lab_unit, name, code, tube, request_names) values (p_branch, p->>'kind', case when p->>'kind' = 'lab' then p->>'lab_unit' end, btrim(p->>'name'), btrim(p->>'code'), btrim(coalesce(p->>'tube', '')), v_names) returning * into t;
      else
        select * into t from lab_rad.tests where id = v_id and branch_id = p_branch for update; if not found then raise exception 'الفحص غير موجود'; end if;
        was := to_jsonb(t);
        if t.kind <> p->>'kind' then raise exception 'نوع الفحص لا يتغيّر. أوقفه وأضف فحصًا جديدًا'; end if;
        update lab_rad.tests set lab_unit = case when kind = 'lab' then p->>'lab_unit' end, name = btrim(p->>'name'), code = btrim(p->>'code'), tube = btrim(coalesce(p->>'tube', '')), request_names = v_names, active = coalesce((p->>'active')::boolean, true) where id = v_id returning * into t;
      end if;
    exception when unique_violation then raise exception 'الكود مستخدم لفحص آخر'; when check_violation then raise exception 'راجع اسم الفحص والكود والأنبوبة'; end;
    perform lab_rad.log(p_branch, me, 'test', t.id::text, was, to_jsonb(t));
  elsif p_action = 'device' then
    if length(btrim(coalesce(p->>'name', ''))) < 2 then raise exception 'اكتب اسم الجهاز'; end if;
    if coalesce(p->>'area', '') not in ('lab', 'xray', 'sonar', 'doppler', 'echo', 'fridge') then raise exception 'اختر نوع الجهاز'; end if;
    begin
      if v_id is null then
        insert into lab_rad.devices(branch_id, area, lab_unit, name) values (p_branch, p->>'area', case when p->>'area' = 'lab' then nullif(p->>'lab_unit', '') end, btrim(p->>'name')) returning * into d;
      else
        select * into d from lab_rad.devices where id = v_id and branch_id = p_branch for update; if not found then raise exception 'الجهاز غير موجود'; end if;
        was := to_jsonb(d);
        if d.area <> p->>'area' then raise exception 'نوع الجهاز لا يتغيّر. أوقفه وأضف جهازًا جديدًا'; end if;
        update lab_rad.devices set lab_unit = case when area = 'lab' then nullif(p->>'lab_unit', '') end, name = btrim(p->>'name'), active = coalesce((p->>'active')::boolean, true) where id = v_id returning * into d;
      end if;
    exception when unique_violation then raise exception 'الاسم مستخدم لجهاز آخر'; when check_violation then raise exception 'راجع اسم الجهاز ونوعه'; end;
    perform lab_rad.log(p_branch, me, 'device', d.id::text, was, to_jsonb(d));
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.setup_view(p_branch);
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on all functions in schema lab_rad from public, anon, authenticated;
-- grant-decision: lab_rad.may
-- grant-decision: lab_rad.access
-- grant-decision: lab_rad.log
-- grant-decision: lab_rad.who
-- grant-decision: lab_rad.order_guard
-- grant-decision: lab_rad.pay_check
-- grant-decision: lab_rad.pay_gate
-- grant-decision: lab_rad.route
-- grant-decision: lab_rad.base
-- grant-decision: lab_rad.tests_json
-- grant-decision: lab_rad.order_json
-- grant-decision: lab_rad.sample_json
-- grant-decision: lab_rad.requests_json
-- grant-decision: lab_rad.samples_view
-- grant-decision: lab_rad.make_orders
-- grant-decision: lab_rad.set_aside
-- grant-decision: lab_rad.close_order
-- grant-decision: lab_rad.setup_view
revoke all on function public.lab_rad_branches(), public.lab_rad_home(uuid), public.lab_rad_samples(uuid), public.lab_rad_patients(uuid, text), public.lab_rad_log(uuid), public.lab_rad_sample_act(uuid, text, jsonb), public.lab_rad_setup(uuid, text, jsonb) from public, anon;
grant execute on function public.lab_rad_branches(), public.lab_rad_home(uuid), public.lab_rad_samples(uuid), public.lab_rad_patients(uuid, text), public.lab_rad_log(uuid), public.lab_rad_sample_act(uuid, text, jsonb), public.lab_rad_setup(uuid, text, jsonb) to authenticated;
-- grant-decision: public.lab_rad_branches
-- grant-decision: public.lab_rad_home
-- grant-decision: public.lab_rad_samples
-- grant-decision: public.lab_rad_patients
-- grant-decision: public.lab_rad_log
-- grant-decision: public.lab_rad_sample_act
-- grant-decision: public.lab_rad_setup

-- the first hospital: a row, switched OFF. The step that opens it is one line, on the owner's word:  update lab_rad.settings set enabled = true where branch_id = …
insert into lab_rad.settings(branch_id, enabled, color) values ('b0000000-0000-4000-8000-000000000002', false, '#026A71');

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
-- ═════ 20261230310000_lab_rad_results.sql
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('lab_rad.orders') is null then raise exception 'طبّق الجزء الأول أولًا'; end if;
  if to_regclass('lab_rad.results') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table lab_rad.analytes (
  id integer generated always as identity primary key, branch_id uuid not null references lab_rad.settings(branch_id), test_id integer not null,
  name text not null check (length(btrim(name)) between 1 and 120), kind text not null check (kind in ('number', 'text')),
  unit text not null default '' check (length(unit) <= 40),                    -- as the lab manager wrote it; '' = none was registered
  active boolean not null default true, sort integer not null default 50, added_by uuid not null references public.admins(id), added_at timestamptz not null default now(),
  unique (id, branch_id), foreign key (test_id, branch_id) references lab_rad.tests(id, branch_id)
);
create unique index analytes_name on lab_rad.analytes(test_id, name) where active;
create table lab_rad.ranges (
  id integer generated always as identity primary key, branch_id uuid not null, analyte_id integer not null,
  sex text not null check (sex in ('any', 'male', 'female')), age_from integer not null default 0 check (age_from >= 0), age_to integer check (age_to > age_from),   -- days; age_to is not included, null = no end
  from_text text not null default '', to_text text not null default '',        -- as typed, for the screen
  low numeric, high numeric, crit_low numeric, crit_high numeric,
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(),
  ended_by uuid references public.admins(id), ended_at timestamptz, end_reason text not null default '' check (length(end_reason) <= 500),
  check (coalesce(low, high, crit_low, crit_high) is not null), check (low < high), check (crit_low < crit_high), check (crit_low < low), check (crit_high > high), check (crit_low < high), check (crit_high > low),
  check ((ended_at is null) = (ended_by is null)), check (ended_at is null or length(btrim(end_reason)) >= 3),
  unique (id, branch_id), foreign key (analyte_id, branch_id) references lab_rad.analytes(id, branch_id)
);
create table lab_rad.results (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, order_id uuid not null, version integer not null check (version > 0),
  state text not null default 'entered' check (state in ('entered', 'replaced', 'returned', 'approved')),
  device_id integer, note text not null default '' check (length(note) <= 1000), reason text not null default '' check (length(reason) <= 500),
  entered_by uuid not null references public.admins(id), entered_at timestamptz not null default now(),
  returned_by uuid references public.admins(id), returned_at timestamptz, return_reason text not null default '' check (length(return_reason) <= 500),
  approved_by uuid references public.admins(id), approved_at timestamptz, approve_note text not null default '' check (length(approve_note) <= 1000),
  check (version = 1 or length(btrim(reason)) >= 3),
  check ((state = 'approved') = (approved_by is not null and approved_at is not null)), check (approved_by is distinct from entered_by),       -- the maker is never the checker
  check ((state = 'returned') = (returned_by is not null and returned_at is not null)), check (state <> 'returned' or length(btrim(return_reason)) >= 3),
  unique (id, branch_id), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id), foreign key (device_id, branch_id) references lab_rad.devices(id, branch_id)
);
create unique index results_one_open on lab_rad.results(order_id) where state = 'entered';
create unique index results_version on lab_rad.results(order_id, version) where state = 'approved';
create table lab_rad.result_values (
  id bigint generated always as identity primary key, branch_id uuid not null, result_id uuid not null, analyte_id integer not null,
  sign text not null default '' check (sign in ('', '<', '>')), value numeric, words text not null default '' check (length(words) <= 500), unit text not null,
  range_id integer, low numeric, high numeric, crit_low numeric, crit_high numeric,
  flag text not null check (flag in ('normal', 'low', 'high', 'critical', 'unsure', 'none', 'text', 'skipped')),
  check ((flag in ('text', 'skipped')) = (value is null)), check ((flag = 'none') = (range_id is null and value is not null)),
  unique (result_id, analyte_id), unique (id, branch_id),
  foreign key (result_id, branch_id) references lab_rad.results(id, branch_id), foreign key (analyte_id, branch_id) references lab_rad.analytes(id, branch_id), foreign key (range_id, branch_id) references lab_rad.ranges(id, branch_id)
);
create table lab_rad.critical_notices (
  value_id bigint primary key, branch_id uuid not null,
  told_name text not null check (length(btrim(told_name)) between 2 and 120), told_role text not null check (told_role in ('doctor', 'emergency', 'nursing')), told_at timestamptz not null,
  method text not null check (method in ('phone', 'in_person', 'other')), read_back boolean not null, note text not null default '' check (length(note) <= 500),
  told_by uuid not null references public.admins(id), recorded_at timestamptz not null default now(),
  foreign key (value_id, branch_id) references lab_rad.result_values(id, branch_id)
);
alter table lab_rad.analytes enable row level security;
alter table lab_rad.ranges enable row level security;
alter table lab_rad.results enable row level security;
alter table lab_rad.result_values enable row level security;
alter table lab_rad.critical_notices enable row level security;
revoke all on lab_rad.analytes, lab_rad.ranges, lab_rad.results, lab_rad.result_values, lab_rad.critical_notices from public, anon, authenticated;

-- ───────────────────────── what can never change, whoever writes ─────────────────────────
create function lab_rad.frozen() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'DELETE' then raise exception 'السجل لا يُحذف'; end if;
  if tg_table_name = 'results' then
    if old.state <> 'entered' then raise exception 'النتيجة المعتمدة لا تُعدَّل. سجّل تصحيحًا بسبب'; end if;
    if (to_jsonb(new) - array['state', 'returned_by', 'returned_at', 'return_reason', 'approved_by', 'approved_at', 'approve_note']) <> (to_jsonb(old) - array['state', 'returned_by', 'returned_at', 'return_reason', 'approved_by', 'approved_at', 'approve_note'])
      then raise exception 'القيم المسجلة لا تُعدَّل. أدخل نتيجة جديدة'; end if;
  elsif tg_table_name = 'ranges' then
    if old.ended_at is not null or new.ended_at is null or (to_jsonb(new) - array['ended_by', 'ended_at', 'end_reason']) <> (to_jsonb(old) - array['ended_by', 'ended_at', 'end_reason']) then raise exception 'المدى لا يُعدَّل. يُنهى ويُسجَّل مدى جديد'; end if;
  else raise exception 'السجل لا يُعدَّل'; end if;
  return new;
end $$;
create trigger frozen before update or delete on lab_rad.results for each row execute function lab_rad.frozen();
create trigger frozen before update or delete on lab_rad.result_values for each row execute function lab_rad.frozen();
create trigger frozen before update or delete on lab_rad.critical_notices for each row execute function lab_rad.frozen();
create trigger frozen before update or delete on lab_rad.ranges for each row execute function lab_rad.frozen();
create function lab_rad.value_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin if (select state from lab_rad.results where id = new.result_id) is distinct from 'entered' then raise exception 'النتيجة المعتمدة لا تُعدَّل. سجّل تصحيحًا بسبب'; end if; return new; end $$;
create trigger value_guard before insert on lab_rad.result_values for each row execute function lab_rad.value_guard();
-- never two ranges for the same person: the analyte's row is locked, then the running ranges are compared
create function lab_rad.range_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform 1 from lab_rad.analytes where id = new.analyte_id and active and kind = 'number' for update; if not found then raise exception 'المؤشر متوقف أو ليس رقميًا'; end if;
  if exists (select 1 from lab_rad.ranges r where r.analyte_id = new.analyte_id and r.ended_at is null and (r.sex = 'any' or new.sex = 'any' or r.sex = new.sex) and int4range(r.age_from, r.age_to) && int4range(new.age_from, new.age_to))
    then raise exception 'يوجد مدى سارٍ لنفس السن والنوع. أنهِه أو عدّله أولًا'; end if;
  return new;
end $$;
create trigger range_guard before insert on lab_rad.ranges for each row execute function lab_rad.range_guard();

-- ───────────────────────── the judgement ─────────────────────────
create function lab_rad.days(p_value numeric, p_unit text) returns integer language sql immutable set search_path = pg_catalog as $$ select round(p_value * case p_unit when 'day' then 1 when 'month' then 30.4375 when 'year' then 365.25 end)::integer $$;
-- the one running range that covers this patient for sure. The age is known to its unit (40 years = any day of that year), so a range that covers only a part of it is not used
create function lab_rad.fit(p_analyte integer, o lab_rad.orders) returns lab_rad.ranges language sql stable security definer set search_path = pg_catalog, public as $$
  select r from lab_rad.ranges r where r.analyte_id = p_analyte and r.ended_at is null and (r.sex = 'any' or r.sex = o.sex)
    and ((r.age_from = 0 and r.age_to is null) or (o.age_value is not null and r.age_from <= lab_rad.days(o.age_value, o.age_unit) and (r.age_to is null or r.age_to >= lab_rad.days(o.age_value + 1, o.age_unit)))) limit 1 $$;
-- «<» and «>» are results the device could not count further: judged only when certain, else «unsure». A value ON a critical limit is critical; a value ON a normal limit is normal
create function lab_rad.judge(p_sign text, v numeric, r lab_rad.ranges) returns text language sql immutable set search_path = pg_catalog as $$
  select case when r.id is null then 'none'
    when p_sign = '' then case when v <= r.crit_low or v >= r.crit_high then 'critical' when v < r.low then 'low' when v > r.high then 'high' when r.low is null and r.high is null then 'unsure' else 'normal' end
    when p_sign = '<' then case when v <= r.crit_low then 'critical' when r.crit_low is null and v <= r.low then 'low' when r.crit_low is null and r.low is null and v <= r.high then 'normal' else 'unsure' end
    else case when v >= r.crit_high then 'critical' when r.crit_high is null and v >= r.high then 'high' when r.crit_high is null and r.high is null and v >= r.low then 'normal' else 'unsure' end end $$;
-- may this device be used now? (part 5 replaces it with the quality log and the faults)
create function lab_rad.device_gate(p_device integer) returns text language sql stable security definer set search_path = pg_catalog, public as $$ select null::text $$;

-- ───────────────────────── reading ─────────────────────────
create function lab_rad.range_json(r lab_rad.ranges) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when r.id is null then null else jsonb_build_object('id', r.id, 'sex', r.sex, 'from', r.from_text, 'to', r.to_text, 'low', r.low, 'high', r.high, 'crit_low', r.crit_low, 'crit_high', r.crit_high,
    'added_by', lab_rad.who(r.added_by), 'added_at', r.added_at, 'ended_by', lab_rad.who(r.ended_by), 'ended_at', r.ended_at, 'end_reason', r.end_reason) end $$;
create function lab_rad.result_json(r lab_rad.results) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when r.id is null then null else jsonb_build_object('id', r.id, 'version', r.version, 'state', r.state, 'note', r.note, 'reason', r.reason, 'device', (select name from lab_rad.devices where id = r.device_id), 'device_id', r.device_id,
    'entered_by', lab_rad.who(r.entered_by), 'entered_by_id', r.entered_by, 'entered_at', r.entered_at, 'approved_by', lab_rad.who(r.approved_by), 'approved_at', r.approved_at, 'approve_note', r.approve_note,
    'returned_by', lab_rad.who(r.returned_by), 'returned_at', r.returned_at, 'return_reason', r.return_reason,
    'values', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'analyte_id', a.id, 'name', a.name, 'unit', v.unit, 'sign', v.sign, 'value', v.value, 'words', v.words, 'flag', v.flag, 'low', v.low, 'high', v.high, 'crit_low', v.crit_low, 'crit_high', v.crit_high,
        'notice', (select jsonb_build_object('told_name', n.told_name, 'told_role', n.told_role, 'told_at', n.told_at, 'method', n.method, 'read_back', n.read_back, 'note', n.note, 'told_by', lab_rad.who(n.told_by)) from lab_rad.critical_notices n where n.value_id = v.id)) order by a.sort, a.id), '[]')
      from lab_rad.result_values v join lab_rad.analytes a on a.id = v.analyte_id where v.result_id = r.id)) end $$;
create function lab_rad.results_view(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select lab_rad.base(p_branch) || jsonb_build_object(
    'devices', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'lab_unit', lab_unit, 'stop', lab_rad.device_gate(id)) order by sort, name), '[]') from lab_rad.devices where branch_id = p_branch and area = 'lab' and active),
    'orders', (select coalesce(jsonb_agg(lab_rad.order_json(o) || jsonb_build_object('sample', lab_rad.sample_json(o.id),
        'analytes', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'unit', a.unit, 'kind', a.kind, 'range', lab_rad.range_json(lab_rad.fit(a.id, o)), 'other_ranges', exists (select 1 from lab_rad.ranges x where x.analyte_id = a.id and x.ended_at is null)) order by a.sort, a.id), '[]') from lab_rad.analytes a where a.test_id = o.test_id and a.active),
        'result', lab_rad.result_json((select r from lab_rad.results r where r.order_id = o.id and r.state = 'entered')),
        'returned', lab_rad.result_json((select r from lab_rad.results r where r.order_id = o.id and r.state = 'returned' and r.entered_at = (select max(entered_at) from lab_rad.results z where z.order_id = o.id) limit 1)),
        'approved', (select coalesce(jsonb_agg(lab_rad.result_json(r) order by r.version desc), '[]') from lab_rad.results r where r.order_id = o.id and r.state = 'approved'))
        order by (o.status = 'approved'), (o.priority <> 'emergency'), o.created_at), '[]')
      from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id where o.branch_id = p_branch and t.kind = 'lab' and o.route = 'inside'
       and (o.status in ('received', 'entered') or (o.status = 'approved' and exists (select 1 from lab_rad.results r where r.order_id = o.id and r.approved_at >= lab_rad.day_start()))))) $$;
create function public.lab_rad_results(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view', 'lab_on'); return lab_rad.results_view(p_branch); end $$;

-- ───────────────────────── entering, telling, approving ─────────────────────────
create function public.lab_rad_result_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; o lab_rad.orders; r lab_rad.results; a lab_rad.analytes; g lab_rad.ranges; x jsonb; v_id uuid; v_ver integer; v text; m text; v_told timestamptz; val lab_rad.result_values; n integer := 0;
begin
  me := lab_rad.access(p_branch, case when p_action in ('approve', 'return') then 'sign' else 'result' end, 'lab_on'); p := coalesce(p, '{}');
  if p_action in ('enter', 'age') then
    select q.* into o from lab_rad.orders q join lab_rad.tests t on t.id = q.test_id where q.id = nullif(p->>'id', '')::uuid and q.branch_id = p_branch and t.kind = 'lab' and q.route = 'inside' for update of q;
    if not found then raise exception 'الطلب غير موجود'; end if;
    if o.status not in ('received', 'entered', 'approved') then raise exception 'العينة لم تُستلم في المعمل بعد'; end if;
  end if;
  if p_action = 'age' then
    if o.status = 'approved' then raise exception 'السن والنوع لا يتغيّران بعد الاعتماد'; end if;
    if coalesce(p->>'age_value', '') !~ '^\d{1,4}$' or coalesce(p->>'age_unit', '') not in ('day', 'month', 'year') or coalesce(p->>'sex', '') not in ('male', 'female') then raise exception 'اكتب السن ووحدته والنوع'; end if;
    update lab_rad.orders set age_value = (p->>'age_value')::integer, age_unit = p->>'age_unit', sex = p->>'sex' where id = o.id;
    perform lab_rad.log(p_branch, me, 'age_fixed', o.id::text, jsonb_build_object('age', o.age_value, 'unit', o.age_unit, 'sex', o.sex), jsonb_build_object('age', p->>'age_value', 'unit', p->>'age_unit', 'sex', p->>'sex'));
  elsif p_action = 'enter' then
    v_ver := 1 + (select count(*) from lab_rad.results where order_id = o.id and state = 'approved');
    if v_ver > 1 and length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب التصحيح'; end if;
    if nullif(p->>'device_id', '') is not null then
      if not exists (select 1 from lab_rad.devices where id = (p->>'device_id')::integer and branch_id = p_branch and area = 'lab' and active) then raise exception 'الجهاز غير موجود'; end if;
      m := lab_rad.device_gate((p->>'device_id')::integer); if m is not null then raise exception '%', m; end if;
    elsif exists (select 1 from lab_rad.devices where branch_id = p_branch and area = 'lab' and active) and not coalesce((p->>'by_hand')::boolean, false) then raise exception 'اختر الجهاز أو «يدوي»'; end if;
    if jsonb_typeof(p->'values') is distinct from 'array' then raise exception 'أدخل القيم'; end if;
    if not exists (select 1 from lab_rad.analytes where test_id = o.test_id and active) then raise exception 'لا توجد مؤشرات مسجلة لهذا الفحص. يضيفها مدير المعمل'; end if;
    update lab_rad.results set state = 'replaced' where order_id = o.id and state = 'entered';
    insert into lab_rad.results(branch_id, order_id, version, device_id, note, reason, entered_by) values (p_branch, o.id, v_ver, nullif(p->>'device_id', '')::integer, left(btrim(coalesce(p->>'note', '')), 1000), left(btrim(coalesce(p->>'reason', '')), 500), me) returning id into v_id;
    for a in select * from lab_rad.analytes where test_id = o.test_id and active order by sort, id loop
      select e into x from jsonb_array_elements(p->'values') e where e->>'analyte_id' = a.id::text limit 1;
      v := btrim(coalesce(x->>'value', ''));
      if coalesce((x->>'skip')::boolean, false) then insert into lab_rad.result_values(branch_id, result_id, analyte_id, unit, flag) values (p_branch, v_id, a.id, a.unit, 'skipped');
      elsif v = '' then raise exception 'أدخل قيمة «%» أو اختر «لم يُقَس»', a.name;
      elsif a.kind = 'text' then insert into lab_rad.result_values(branch_id, result_id, analyte_id, unit, words, flag) values (p_branch, v_id, a.id, a.unit, left(v, 500), 'text'); n := n + 1;
      else
        if v !~ '^[<>]?\s*-?\d{1,9}(\.\d{1,6})?$' then raise exception 'قيمة «%» تُكتب بالأرقام', a.name; end if;
        g := lab_rad.fit(a.id, o); m := substring(v from '^[<>]'); v := btrim(regexp_replace(v, '^[<>]', ''));
        insert into lab_rad.result_values(branch_id, result_id, analyte_id, sign, value, unit, range_id, low, high, crit_low, crit_high, flag)
          values (p_branch, v_id, a.id, coalesce(m, ''), v::numeric, a.unit, g.id, g.low, g.high, g.crit_low, g.crit_high, lab_rad.judge(coalesce(m, ''), v::numeric, g)); n := n + 1;
      end if;
    end loop;
    if n = 0 then raise exception 'أدخل قيمة واحدة على الأقل'; end if;
    update lab_rad.orders set status = 'entered' where id = o.id;
    perform lab_rad.log(p_branch, me, case when v_ver > 1 then 'correction_entered' else 'result_entered' end, o.id::text, null, jsonb_build_object('result', v_id, 'version', v_ver), p->>'reason');
  elsif p_action = 'notice' then
    select z.* into val from lab_rad.result_values z join lab_rad.results q on q.id = z.result_id where z.id = nullif(p->>'value_id', '')::bigint and z.branch_id = p_branch and z.flag = 'critical' and q.state = 'entered';
    if not found then raise exception 'القيمة غير موجودة أو ليست حرجة'; end if;
    if exists (select 1 from lab_rad.critical_notices where value_id = val.id) then raise exception 'التبليغ مسجل من قبل'; end if;
    if length(btrim(coalesce(p->>'told_name', ''))) < 2 then raise exception 'اكتب اسم من تم تبليغه'; end if;
    if coalesce(p->>'told_role', '') not in ('doctor', 'emergency', 'nursing') then raise exception 'اختر صفته'; end if;
    if coalesce(p->>'method', '') not in ('phone', 'in_person', 'other') then raise exception 'اختر طريقة التبليغ'; end if;
    if jsonb_typeof(p->'read_back') is distinct from 'boolean' then raise exception 'اختر إذا كان أعاد قراءة القيمة'; end if;
    if coalesce(p->>'told_at', '') !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d$' then raise exception 'اكتب وقت التبليغ'; end if;
    v_told := (p->>'told_at')::timestamp at time zone 'Africa/Cairo';
    if v_told > now() then raise exception 'وقت التبليغ لم يأتِ بعد'; end if;
    if v_told < (select received_at from lab_rad.samples s join lab_rad.results q on q.order_id = s.order_id where q.id = val.result_id and s.rejected_at is null) - interval '1 minute' then raise exception 'وقت التبليغ قبل استلام العينة'; end if;
    insert into lab_rad.critical_notices(value_id, branch_id, told_name, told_role, told_at, method, read_back, note, told_by) values (val.id, p_branch, btrim(p->>'told_name'), p->>'told_role', v_told, p->>'method', (p->>'read_back')::boolean, left(btrim(coalesce(p->>'note', '')), 500), me);
    perform lab_rad.log(p_branch, me, 'critical_told', val.id::text, null, jsonb_build_object('name', p->>'told_name'));
  elsif p_action in ('approve', 'return') then
    select * into r from lab_rad.results where id = nullif(p->>'result_id', '')::uuid and branch_id = p_branch for update;
    if not found or r.state <> 'entered' then raise exception 'النتيجة تغيّرت. راجع القائمة مرة أخرى'; end if;
    select * into o from lab_rad.orders where id = r.order_id for update;
    if p_action = 'return' then
      if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب الإرجاع'; end if;
      update lab_rad.results set state = 'returned', returned_by = me, returned_at = now(), return_reason = left(btrim(p->>'reason'), 500) where id = r.id;
      update lab_rad.orders set status = 'received' where id = o.id;
      perform lab_rad.log(p_branch, me, 'result_returned', o.id::text, null, jsonb_build_object('result', r.id), p->>'reason');
    else
      if r.entered_by = me then raise exception 'من أدخل النتيجة لا يعتمدها'; end if;
      if exists (select 1 from lab_rad.result_values z where z.result_id = r.id and z.flag = 'critical' and not exists (select 1 from lab_rad.critical_notices c where c.value_id = z.id)) then raise exception 'لا تُعتمد النتيجة قبل توثيق تبليغ القيمة الحرجة'; end if;
      select string_agg(q.name, '، ') into m from lab_rad.result_values z join lab_rad.analytes q on q.id = z.analyte_id where z.result_id = r.id and z.value is not null and (lab_rad.fit(q.id, o)).id is distinct from z.range_id;
      if m is not null then raise exception 'تغيّر المدى المرجعي بعد الإدخال: %. أرجع النتيجة للفني لحفظها من جديد', m; end if;
      update lab_rad.results set state = 'approved', approved_by = me, approved_at = now(), approve_note = left(btrim(coalesce(p->>'note', '')), 1000) where id = r.id;
      update lab_rad.orders set status = 'approved' where id = o.id;
      perform lab_rad.log(p_branch, me, 'result_approved', o.id::text, null, jsonb_build_object('result', r.id, 'version', r.version), p->>'note');
    end if;
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.results_view(p_branch);
end $$;

-- ───────────────────────── what the lab manager enters ─────────────────────────
create function public.lab_rad_ranges(p_branch uuid, p_action text default 'view', p jsonb default '{}') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; t lab_rad.tests; a lab_rad.analytes; r lab_rad.ranges; f numeric; e numeric; u1 text := nullif(p->>'from_unit', ''); u2 text := nullif(p->>'to_unit', ''); d1 integer; d2 integer;
begin
  me := lab_rad.access(p_branch, case p_action when 'view' then 'view' else 'approve' end); p := coalesce(p, '{}');
  select * into t from lab_rad.tests where id = nullif(p->>'test_id', '')::integer and branch_id = p_branch and kind = 'lab'; if not found then raise exception 'الفحص غير موجود'; end if;
  if p_action not in ('view', 'analyte') then select * into a from lab_rad.analytes where id = nullif(p->>'analyte_id', '')::integer and test_id = t.id for update; if not found then raise exception 'المؤشر غير موجود'; end if; end if;
  if p_action = 'view' then null;
  elsif p_action = 'analyte' then
    if btrim(coalesce(p->>'name', '')) = '' then raise exception 'اكتب اسم المؤشر'; end if;
    if coalesce(p->>'kind', '') not in ('number', 'text') then raise exception 'اختر نوع النتيجة'; end if;
    begin insert into lab_rad.analytes(branch_id, test_id, name, kind, unit, added_by) values (p_branch, t.id, btrim(p->>'name'), p->>'kind', btrim(coalesce(p->>'unit', '')), me) returning * into a;
    exception when unique_violation then raise exception 'المؤشر موجود بالفعل'; when check_violation then raise exception 'راجع اسم المؤشر ووحدته'; end;
    perform lab_rad.log(p_branch, me, 'analyte_added', a.id::text, null, to_jsonb(a));
  elsif p_action = 'analyte_stop' then
    if not a.active then raise exception 'المؤشر متوقف بالفعل'; end if;
    if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب السبب'; end if;
    update lab_rad.ranges set ended_by = me, ended_at = now(), end_reason = left(btrim(p->>'reason'), 500) where analyte_id = a.id and ended_at is null;
    update lab_rad.analytes set active = false where id = a.id;
    perform lab_rad.log(p_branch, me, 'analyte_stopped', a.id::text, to_jsonb(a), null, p->>'reason');
  elsif p_action in ('range', 'range_end') then
    if nullif(p->>'range_id', '') is not null then
      select * into r from lab_rad.ranges where id = (p->>'range_id')::integer and analyte_id = a.id and ended_at is null; if not found then raise exception 'المدى غير سارٍ'; end if;
      if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب التغيير'; end if;
      update lab_rad.ranges set ended_by = me, ended_at = now(), end_reason = left(btrim(p->>'reason'), 500) where id = r.id;
    elsif p_action = 'range_end' then raise exception 'المدى غير سارٍ'; end if;
    if p_action = 'range' then
      f := lab_rad.num(p->>'from', 'اكتب السن بالأرقام'); e := lab_rad.num(p->>'to', 'اكتب السن بالأرقام');
      if (f is not null and coalesce(u1, '') not in ('day', 'month', 'year')) or (e is not null and coalesce(u2, '') not in ('day', 'month', 'year')) then raise exception 'اختر وحدة السن'; end if;
      d1 := coalesce(lab_rad.days(f, u1), 0); d2 := lab_rad.days(e, u2);
      begin
        insert into lab_rad.ranges(branch_id, analyte_id, sex, age_from, age_to, from_text, to_text, low, high, crit_low, crit_high, added_by)
          values (p_branch, a.id, coalesce(nullif(p->>'sex', ''), '-'), d1, d2, case when f is not null then trim_scale(f) || ' ' || u1 else '' end, case when e is not null then trim_scale(e) || ' ' || u2 else '' end,
            lab_rad.num(p->>'low', 'الحدود تُكتب بالأرقام'), lab_rad.num(p->>'high', 'الحدود تُكتب بالأرقام'), lab_rad.num(p->>'crit_low', 'الحدود تُكتب بالأرقام'), lab_rad.num(p->>'crit_high', 'الحدود تُكتب بالأرقام'), me) returning * into r;
      exception when check_violation then raise exception 'راجع النوع والسن وترتيب الحدود: الحرج الأدنى، ثم أقل الطبيعي، ثم أعلى الطبيعي، ثم الحرج الأعلى'; end;
    end if;
    perform lab_rad.log(p_branch, me, case p_action when 'range' then 'range_set' else 'range_ended' end, r.id::text, case when p_action = 'range_end' then to_jsonb(r) end, case when p_action = 'range' then to_jsonb(r) || jsonb_build_object('name', a.name) end, p->>'reason');
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.base(p_branch) || jsonb_build_object('test', jsonb_build_object('id', t.id, 'name', t.name, 'code', t.code), 'analytes', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'kind', q.kind, 'unit', q.unit, 'active', q.active, 'added_by', lab_rad.who(q.added_by), 'added_at', q.added_at,
      'ranges', (select coalesce(jsonb_agg(lab_rad.range_json(z) order by (z.ended_at is not null), z.age_from, z.id desc), '[]') from lab_rad.ranges z where z.analyte_id = q.id)) order by q.active desc, q.sort, q.id), '[]') from lab_rad.analytes q where q.test_id = t.id));
end $$;

revoke all on all functions in schema lab_rad from public, anon, authenticated;
-- grant-decision: lab_rad.frozen
-- grant-decision: lab_rad.value_guard
-- grant-decision: lab_rad.range_guard
-- grant-decision: lab_rad.fit
-- grant-decision: lab_rad.device_gate
-- grant-decision: lab_rad.range_json
-- grant-decision: lab_rad.result_json
-- grant-decision: lab_rad.results_view
revoke all on function public.lab_rad_results(uuid), public.lab_rad_result_act(uuid, text, jsonb), public.lab_rad_ranges(uuid, text, jsonb) from public, anon;
grant execute on function public.lab_rad_results(uuid), public.lab_rad_result_act(uuid, text, jsonb), public.lab_rad_ranges(uuid, text, jsonb) to authenticated;
-- grant-decision: public.lab_rad_results
-- grant-decision: public.lab_rad_result_act
-- grant-decision: public.lab_rad_ranges

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
-- ═════ 20261230315000_lab_rad_reports.sql
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('lab_rad.results') is null then raise exception 'طبّق الجزء الثاني أولًا'; end if;
  if to_regclass('lab_rad.deliveries') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
create table lab_rad.deliveries (
  id bigint generated always as identity primary key, branch_id uuid not null, order_id uuid not null, version integer not null check (version > 0),
  given_to text not null check (given_to in ('patient', 'relative', 'doctor')), name text not null check (length(btrim(name)) between 2 and 120),
  given_by uuid not null references public.admins(id), given_at timestamptz not null default now(), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create index deliveries_order on lab_rad.deliveries(order_id);
alter table lab_rad.deliveries enable row level security;
revoke all on lab_rad.deliveries from public, anon, authenticated;
create trigger frozen before update or delete on lab_rad.deliveries for each row execute function lab_rad.frozen();

create function lab_rad.deliveries_json(p_order uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('version', version, 'given_to', given_to, 'name', name, 'by', lab_rad.who(given_by), 'at', given_at) order by id desc), '[]') from lab_rad.deliveries where order_id = p_order $$;
-- without a search: approved in the last seven days; with one: this patient's reports, any date
create function lab_rad.reports_view(p_branch uuid, p_q text) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with l as (select o, (select r from lab_rad.results r where r.order_id = o.id and r.state = 'approved' order by r.version desc limit 1) r
      from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id join public.patients p on p.id = o.patient_id and p.branch_id = p_branch
     where o.branch_id = p_branch and t.kind = 'lab' and (length(btrim(coalesce(p_q, ''))) < 2 or position(lower(btrim(p_q)) in lower(p.full_name || ' ' || p.patient_code)) > 0)),
  k as (select o, r from l where (r).id is not null and (length(btrim(coalesce(p_q, ''))) >= 2 or (r).approved_at > now() - interval '7 days') order by (r).approved_at desc limit 200)
  select lab_rad.base(p_branch) || jsonb_build_object('today', (select count(*) from lab_rad.results where branch_id = p_branch and approved_at >= lab_rad.day_start()),
    'orders', (select coalesce(jsonb_agg(lab_rad.order_json(o) || jsonb_build_object('is_test', (o).is_test, 'sample', lab_rad.sample_json((o).id), 'deliveries', lab_rad.deliveries_json((o).id), 'fixing', (o).status = 'entered',
      'approved', (select jsonb_agg(lab_rad.result_json(z) order by z.version desc) from lab_rad.results z where z.order_id = (k.o).id and z.state = 'approved')) order by (r).approved_at desc), '[]') from k)) $$;
create function public.lab_rad_reports(p_branch uuid, p_q text default '') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view', 'lab_on'); return lab_rad.reports_view(p_branch, p_q); end $$;
create function lab_rad.deliver(p_branch uuid, me uuid, p jsonb, p_version integer) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_version is null then raise exception 'التقرير غير معتمد'; end if;
  if p->>'version' is distinct from p_version::text then raise exception 'صدرت نسخة أحدث من التقرير. افتحه مرة أخرى'; end if;
  if coalesce(p->>'given_to', '') not in ('patient', 'relative', 'doctor') then raise exception 'اختر المستلم'; end if;
  if length(btrim(coalesce(p->>'name', ''))) < 2 then raise exception 'اكتب اسم المستلم'; end if;
  insert into lab_rad.deliveries(branch_id, order_id, version, given_to, name, given_by) values (p_branch, (p->>'id')::uuid, p_version, p->>'given_to', left(btrim(p->>'name'), 120), me);
  perform lab_rad.log(p_branch, me, 'report_given', p->>'id', null, jsonb_build_object('name', p->>'name', 'version', p_version));
end $$;
create function public.lab_rad_report_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := lab_rad.access(p_branch, 'result', 'lab_on');
begin
  if p_action = 'give' then
    if exists (select 1 from lab_rad.orders where id = nullif(p->>'id', '')::uuid and branch_id = p_branch and status = 'entered') then raise exception 'التقرير قيد التصحيح. انتظر النسخة الجديدة'; end if;
    perform lab_rad.deliver(p_branch, me, p, (select max(r.version) from lab_rad.results r where r.order_id = nullif(p->>'id', '')::uuid and r.branch_id = p_branch and r.state = 'approved'));
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.reports_view(p_branch, p->>'q');
end $$;

revoke all on all functions in schema lab_rad from public, anon, authenticated;
-- grant-decision: lab_rad.deliveries_json
-- grant-decision: lab_rad.reports_view
-- grant-decision: lab_rad.deliver
revoke all on function public.lab_rad_reports(uuid, text), public.lab_rad_report_act(uuid, text, jsonb) from public, anon;
grant execute on function public.lab_rad_reports(uuid, text), public.lab_rad_report_act(uuid, text, jsonb) to authenticated;
-- grant-decision: public.lab_rad_reports
-- grant-decision: public.lab_rad_report_act

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
-- ═════ 20261230320000_lab_rad_radiology.sql
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('lab_rad.deliveries') is null then raise exception 'طبّق الجزء الثالث أولًا'; end if;
  if to_regclass('lab_rad.exams') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.patient_files') is null or to_regclass('public.patient_echo_reports') is null then raise exception 'ملفات المرضى أو تقرير الإيكو غير موجود'; end if;
end $$;

create table lab_rad.exams (
  order_id uuid primary key, branch_id uuid not null, device_id integer,
  tech_id uuid references public.admins(id), doctor_id uuid not null references public.admins(id),
  started_by uuid not null references public.admins(id), started_at timestamptz not null default now(),
  ended_by uuid references public.admins(id), ended_at timestamptz check (ended_at >= started_at),
  films integer check (films between 0 and 50), film_size text not null default '' check (length(film_size) <= 40), prints integer check (prints between 0 and 100),
  note text not null default '' check (length(note) <= 1000), check ((ended_at is null) = (ended_by is null)),
  foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id), foreign key (device_id, branch_id) references lab_rad.devices(id, branch_id)
);
create table lab_rad.repeats (
  id bigint generated always as identity primary key, branch_id uuid not null, order_id uuid not null,
  reason text not null check (reason in ('moved', 'position', 'exposure', 'other')), note text not null default '' check (length(note) <= 500), films integer check (films between 0 and 50),
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(), check (reason <> 'other' or length(btrim(note)) >= 3),
  foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create table lab_rad.order_files (                                              -- pictures of an exam (and, in part 6, the file of an outside lab's result)
  order_id uuid not null, branch_id uuid not null, file_id uuid not null, added_by uuid not null references public.admins(id), added_at timestamptz not null default now(),
  primary key (order_id, file_id), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create table lab_rad.templates (
  id integer generated always as identity primary key, branch_id uuid not null references lab_rad.settings(branch_id), kind text not null check (kind in ('xray', 'sonar', 'doppler')),
  name text not null check (length(btrim(name)) between 2 and 80), findings text not null default '' check (length(findings) <= 4000), impression text not null default '' check (length(impression) <= 2000), recommendation text not null default '' check (length(recommendation) <= 2000),
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(), ended_by uuid references public.admins(id), ended_at timestamptz,
  check ((ended_at is null) = (ended_by is null)), check (length(btrim(findings || impression || recommendation)) > 0), unique (id, branch_id)
);
create unique index templates_name on lab_rad.templates(branch_id, kind, name) where ended_at is null;
create table lab_rad.field_units (
  id integer generated always as identity primary key, branch_id uuid not null references lab_rad.settings(branch_id), field text not null check (field in ('psv', 'edv')), unit text not null check (length(btrim(unit)) between 1 and 20),
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(), ended_by uuid references public.admins(id), ended_at timestamptz, check ((ended_at is null) = (ended_by is null))
);
create unique index field_units_one on lab_rad.field_units(branch_id, field) where ended_at is null;
create table lab_rad.exam_reports (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, order_id uuid not null, version integer not null check (version > 0),
  state text not null default 'draft' check (state in ('draft', 'approved')), body jsonb not null default '{}', impression text not null default '' check (length(impression) <= 4000), recommendation text not null default '' check (length(recommendation) <= 4000),
  template_id integer, echo_report_id uuid, reason text not null default '' check (length(reason) <= 500),
  written_by uuid not null references public.admins(id), written_at timestamptz not null default now(), approved_by uuid references public.admins(id), approved_at timestamptz,
  check ((state = 'approved') = (approved_by is not null and approved_at is not null)), check (version = 1 or length(btrim(reason)) >= 3),
  unique (order_id, version), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id), foreign key (template_id, branch_id) references lab_rad.templates(id, branch_id)
);
create unique index exam_reports_one_draft on lab_rad.exam_reports(order_id) where state = 'draft';
alter table lab_rad.exams enable row level security;
alter table lab_rad.repeats enable row level security;
alter table lab_rad.order_files enable row level security;
alter table lab_rad.templates enable row level security;
alter table lab_rad.field_units enable row level security;
alter table lab_rad.exam_reports enable row level security;
revoke all on lab_rad.exams, lab_rad.repeats, lab_rad.order_files, lab_rad.templates, lab_rad.field_units, lab_rad.exam_reports from public, anon, authenticated;

create function lab_rad.end_only() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'DELETE' then raise exception 'السجل لا يُحذف'; end if;
  if to_jsonb(old)->>'ended_at' is not null or to_jsonb(new)->>'ended_at' is null or (to_jsonb(new) - array['ended_by', 'ended_at', 'end_reason']) <> (to_jsonb(old) - array['ended_by', 'ended_at', 'end_reason']) then raise exception 'السجل لا يُعدَّل. يُنهى ويبدأ سجل جديد'; end if;
  return new;
end $$;
create trigger end_only before update or delete on lab_rad.templates for each row execute function lab_rad.end_only();
create trigger end_only before update or delete on lab_rad.field_units for each row execute function lab_rad.end_only();
create trigger frozen before update or delete on lab_rad.repeats for each row execute function lab_rad.frozen();
create function lab_rad.exam_report_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'DELETE' then raise exception 'السجل لا يُحذف'; end if;
  if old.state = 'approved' then raise exception 'التقرير المعتمد لا يُعدَّل. اكتب نسخة جديدة بسبب'; end if;
  return new;
end $$;
create trigger exam_report_guard before update or delete on lab_rad.exam_reports for each row execute function lab_rad.exam_report_guard();
-- ───────────────────────── reading ─────────────────────────
create function lab_rad.exam_report_json(r lab_rad.exam_reports) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when r.id is null then null else jsonb_build_object('id', r.id, 'version', r.version, 'state', r.state, 'body', r.body, 'impression', r.impression, 'recommendation', r.recommendation, 'reason', r.reason, 'template_id', r.template_id,
    'echo', (select jsonb_build_object('id', e.id, 'date', e.report_date, 'doctor', e.doctor_name) from public.patient_echo_reports e where e.id = r.echo_report_id), 'echo_linked', r.echo_report_id is not null,
    'written_by', lab_rad.who(r.written_by), 'written_at', r.written_at, 'approved_by', lab_rad.who(r.approved_by), 'approved_at', r.approved_at) end $$;
create function lab_rad.files_json(p_order uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'name', f.file_name, 'type', f.mime_type, 'at', x.added_at, 'by', lab_rad.who(x.added_by)) order by x.added_at), '[]') from lab_rad.order_files x join public.patient_files f on f.id = x.file_id where x.order_id = p_order $$;
create function lab_rad.exams_view(p_branch uuid, p_q text) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with k as (select o, x, t.kind from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id join public.patients p on p.id = o.patient_id and p.branch_id = p_branch left join lab_rad.exams x on x.order_id = o.id
    where o.branch_id = p_branch and t.kind <> 'lab' and case when length(btrim(coalesce(p_q, ''))) >= 2 then o.status <> 'closed' and position(lower(btrim(p_q)) in lower(p.full_name || ' ' || p.patient_code)) > 0
      else o.status in ('waiting', 'started', 'ended') or (o.status = 'reported' and exists (select 1 from lab_rad.exam_reports r where r.order_id = o.id and r.approved_at > now() - interval '7 days')) end
    order by o.created_at desc limit 300)
  select lab_rad.base(p_branch) || jsonb_build_object('tests', lab_rad.tests_json(p_branch, false), 'requests', lab_rad.requests_json(p_branch, 'radiology'),
    'approved_today', (select count(distinct order_id) from lab_rad.exam_reports where branch_id = p_branch and approved_at >= lab_rad.day_start()),
    'devices', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'area', area, 'stop', lab_rad.device_gate(id)) order by sort, name), '[]') from lab_rad.devices where branch_id = p_branch and area in ('xray', 'sonar', 'doppler', 'echo') and active),
    'staff', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'duty', s.duty) order by a.name), '[]') from lab_rad.staff s join public.admins a on a.id = s.admin_id and a.active where s.branch_id = p_branch and s.duty in ('rad_tech', 'rad_doctor')),
    'units', (select coalesce(jsonb_object_agg(field, unit), '{}') from lab_rad.field_units where branch_id = p_branch and ended_at is null),
    'templates', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'name', name, 'findings', findings, 'impression', impression, 'recommendation', recommendation, 'by', lab_rad.who(added_by), 'at', added_at) order by kind, name), '[]') from lab_rad.templates where branch_id = p_branch and ended_at is null),
    'orders', (select coalesce(jsonb_agg(lab_rad.order_json(o) || jsonb_build_object('is_test', (o).is_test, 'files', lab_rad.files_json((o).id), 'deliveries', lab_rad.deliveries_json((o).id),
        'exam', case when (x).order_id is not null then jsonb_build_object('device', (select name from lab_rad.devices where id = (x).device_id), 'tech', lab_rad.who((x).tech_id), 'doctor', lab_rad.who((x).doctor_id), 'started_at', (x).started_at, 'ended_at', (x).ended_at, 'films', (x).films, 'film_size', (x).film_size, 'prints', (x).prints, 'note', (x).note) end,
        'repeats', (select coalesce(jsonb_agg(jsonb_build_object('reason', r.reason, 'note', r.note, 'films', r.films, 'at', r.added_at, 'by', lab_rad.who(r.added_by)) order by r.id), '[]') from lab_rad.repeats r where r.order_id = (k.o).id),
        'draft', lab_rad.exam_report_json((select r from lab_rad.exam_reports r where r.order_id = (k.o).id and r.state = 'draft')),
        'approved', (select coalesce(jsonb_agg(lab_rad.exam_report_json(r) order by r.version desc), '[]') from lab_rad.exam_reports r where r.order_id = (k.o).id and r.state = 'approved'),
        'echo_reports', case when kind = 'echo' and (o).status in ('ended', 'reported') then (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'date', e.report_date, 'doctor', e.doctor_name) order by e.report_date desc), '[]') from public.patient_echo_reports e where e.patient_id = (k.o).patient_id) else '[]' end)
      order by ((o).status = 'reported'), ((o).priority <> 'emergency'), (o).created_at), '[]') from k)) $$;
create function public.lab_rad_exams(p_branch uuid, p_q text default '') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view', 'radiology_on'); return lab_rad.exams_view(p_branch, p_q); end $$;

-- ───────────────────────── a file of the patient, uploaded by the existing upload, tied to the order ─────────────────────────
create function lab_rad.tie_file(p_branch uuid, me uuid, p_order uuid, p_file uuid, p_category text) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare o lab_rad.orders;
begin
  select * into o from lab_rad.orders where id = p_order and branch_id = p_branch;
  if not found or not exists (select 1 from public.patient_files where id = p_file and patient_id = o.patient_id and category = p_category) then raise exception 'الملف ليس من ملف هذا المريض'; end if;
  insert into lab_rad.order_files(order_id, branch_id, file_id, added_by) values (o.id, p_branch, p_file, me) on conflict do nothing;
  perform lab_rad.log(p_branch, me, 'file_added', o.id::text, null, null);
end $$;

-- the shape of a report: what may be written, checked before it is approved. Returns the cleaned body
create function lab_rad.clean_body(p_branch uuid, p_kind text, b jsonb, p_strict boolean) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare k text; x jsonb; l jsonb := '[]'; f text; n jsonb;
begin
  b := coalesce(b, '{}');
  if p_kind = 'xray' then
    if p_strict and length(btrim(coalesce(b->>'findings', ''))) < 3 then raise exception 'اكتب الوصف'; end if;
    return jsonb_build_object('findings', left(btrim(coalesce(b->>'findings', '')), 4000));
  elsif p_kind = 'sonar' then
    foreach k in array array['liver', 'gallbladder', 'spleen', 'kidneys', 'pelvis', 'obstetrics'] loop
      select e into x from jsonb_array_elements(case when jsonb_typeof(b->'organs') = 'array' then b->'organs' else '[]' end) e where e->>'key' = k limit 1;
      if p_strict and coalesce(x->>'state', '') not in ('normal', 'note', 'not_done') then raise exception 'حدد حالة كل عضو أو «لم يُفحص»'; end if;
      if p_strict and x->>'state' = 'note' and length(btrim(coalesce(x->>'note', ''))) < 2 then raise exception 'اكتب ملاحظة العضو الذي به ملاحظة'; end if;
      l := l || jsonb_build_object('key', k, 'state', case when x->>'state' in ('normal', 'note', 'not_done') then x->>'state' else '' end, 'note', case when x->>'state' = 'note' then left(btrim(coalesce(x->>'note', '')), 1000) else '' end);
    end loop;
    if p_strict and not exists (select 1 from jsonb_array_elements(l) e where e->>'state' <> 'not_done') then raise exception 'لم يُفحص أي عضو'; end if;
    return jsonb_build_object('organs', l);
  elsif p_kind = 'doppler' then
    for x in select e from jsonb_array_elements(case when jsonb_typeof(b->'vessels') = 'array' then b->'vessels' else '[]' end) e limit 30 loop
      if p_strict and btrim(coalesce(x->>'name', '')) = '' then raise exception 'اكتب اسم الوعاء'; end if;
      if p_strict and coalesce(x->>'state', '') not in ('patent', 'thrombosis', 'stenosis') then raise exception 'حدد حالة كل وعاء'; end if;
      n := jsonb_build_object('name', left(btrim(coalesce(x->>'name', '')), 120), 'state', case when x->>'state' in ('patent', 'thrombosis', 'stenosis') then x->>'state' else '' end);
      foreach f in array array['psv', 'edv', 'ri', 'pi'] loop n := n || jsonb_build_object(f, coalesce(trim_scale(lab_rad.num(x->>f, 'القياسات تُكتب بالأرقام'))::text, '')); end loop;
      l := l || n;
    end loop;
    if p_strict and jsonb_array_length(l) = 0 then raise exception 'أضف وعاءً واحدًا على الأقل'; end if;
    return jsonb_build_object('vessels', l, 'units', (select coalesce(jsonb_object_agg(field, unit), '{}') from lab_rad.field_units where branch_id = p_branch and ended_at is null));
  end if;
  raise exception 'تقرير الإيكو يُكتب من ملف المريض';
end $$;

-- ───────────────────────── doing the exam, writing the report ─────────────────────────
create function public.lab_rad_exam_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; o lab_rad.orders; v_kind text; e lab_rad.exams; r lab_rad.exam_reports; t lab_rad.templates; m text; v_ver integer; b jsonb; kinds constant text[] := array['xray', 'sonar', 'doppler', 'echo'];
begin
  me := lab_rad.access(p_branch, case when p_action in ('order', 'aside') then 'order' when p_action in ('draft', 'approve', 'echo', 'template', 'template_end', 'unit') then 'report' else 'exam' end, 'radiology_on'); p := coalesce(p, '{}');
  if p_action in ('start', 'repeat', 'end', 'file', 'draft', 'approve', 'echo') then
    select x.* into o from lab_rad.orders x join lab_rad.tests q on q.id = x.test_id where x.id = nullif(p->>'id', '')::uuid and x.branch_id = p_branch and q.kind <> 'lab' for update of x;
    if not found then raise exception 'الطلب غير موجود'; end if;
    select kind into v_kind from lab_rad.tests where id = o.test_id; select * into e from lab_rad.exams where order_id = o.id;
  end if;
  if p_action = 'order' then perform lab_rad.make_orders(p_branch, me, p, kinds);
  elsif p_action = 'aside' then perform lab_rad.set_aside(p_branch, me, p, 'radiology');
  elsif p_action = 'close' then perform lab_rad.close_order(p_branch, me, p, kinds, array['waiting']);
  elsif p_action = 'start' then
    if o.status <> 'waiting' then raise exception 'بدأ الفحص من قبل'; end if;
    perform lab_rad.pay_gate(o.id);
    if nullif(p->>'device_id', '') is not null then
      if not exists (select 1 from lab_rad.devices where id = (p->>'device_id')::integer and branch_id = p_branch and area = v_kind and active) then raise exception 'الجهاز غير موجود'; end if;
      m := lab_rad.device_gate((p->>'device_id')::integer); if m is not null then raise exception '%', m; end if;
    elsif exists (select 1 from lab_rad.devices where branch_id = p_branch and area = v_kind and active) then raise exception 'اختر الجهاز'; end if;
    if v_kind = 'xray' and not exists (select 1 from lab_rad.staff where branch_id = p_branch and duty = 'rad_tech' and admin_id::text = p->>'tech_id') then raise exception 'اختر فني الأشعة المنفذ'; end if;
    if not exists (select 1 from lab_rad.staff where branch_id = p_branch and duty = 'rad_doctor' and admin_id::text = p->>'doctor_id') then raise exception '%', case when v_kind = 'xray' then 'اختر طبيب التقرير' else 'اختر الطبيب الفاحص' end; end if;
    insert into lab_rad.exams(order_id, branch_id, device_id, tech_id, doctor_id, started_by) values (o.id, p_branch, nullif(p->>'device_id', '')::integer, case when v_kind = 'xray' then (p->>'tech_id')::uuid end, (p->>'doctor_id')::uuid, me);
    update lab_rad.orders set status = 'started' where id = o.id; perform lab_rad.log(p_branch, me, 'exam_started', o.id::text, null, null);
  elsif p_action in ('repeat', 'end') then
    if o.status <> 'started' then raise exception 'المريض ليس على الجهاز الآن'; end if;
    if coalesce(p->>'films', '') !~ '^\d{0,2}$' or coalesce(p->>'prints', '') !~ '^\d{0,3}$' then raise exception 'اكتب العدد بالأرقام'; end if;
    if v_kind = 'xray' and coalesce(p->>'films', '') = '' then raise exception 'اكتب عدد الأفلام، أو 0 للتسليم الرقمي'; end if;
    if p_action = 'repeat' then
      if coalesce(p->>'reason', '') not in ('moved', 'position', 'exposure', 'other') then raise exception 'اختر سبب الإعادة'; end if;
      if p->>'reason' = 'other' and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الإعادة'; end if;
      insert into lab_rad.repeats(branch_id, order_id, reason, note, films, added_by) values (p_branch, o.id, p->>'reason', left(btrim(coalesce(p->>'note', '')), 500), nullif(p->>'films', '')::integer, me);
      perform lab_rad.log(p_branch, me, 'exam_repeated', o.id::text, null, null, p->>'note');
    else
      begin update lab_rad.exams set ended_by = me, ended_at = now(), films = nullif(p->>'films', '')::integer, film_size = left(btrim(coalesce(p->>'film_size', '')), 40), prints = nullif(p->>'prints', '')::integer, note = left(btrim(coalesce(p->>'note', '')), 1000) where order_id = o.id;
      exception when check_violation then raise exception 'راجع عدد الأفلام والصور'; end;
      update lab_rad.orders set status = 'ended' where id = o.id; perform lab_rad.log(p_branch, me, 'exam_ended', o.id::text, null, null);
    end if;
  elsif p_action = 'file' then
    if o.status in ('waiting', 'closed') then raise exception 'ابدأ الفحص أولًا'; end if;
    perform lab_rad.tie_file(p_branch, me, o.id, nullif(p->>'file_id', '')::uuid, 'radiology');
  elsif p_action in ('draft', 'approve', 'echo') then
    if o.status not in ('ended', 'reported') then raise exception 'أنهِ الفحص أولًا'; end if;
    v_ver := 1 + (select count(*) from lab_rad.exam_reports where order_id = o.id and state = 'approved');
    if v_ver > 1 and length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب التصحيح'; end if;
    if p_action = 'echo' then
      if v_kind <> 'echo' then raise exception 'الفحص ليس إيكو'; end if;
      if not exists (select 1 from public.patient_echo_reports where id = nullif(p->>'echo_report_id', '')::uuid and patient_id = o.patient_id) then raise exception 'اختر تقرير الإيكو من ملف المريض'; end if;
      insert into lab_rad.exam_reports(branch_id, order_id, version, state, echo_report_id, reason, written_by, approved_by, approved_at) values (p_branch, o.id, v_ver, 'approved', (p->>'echo_report_id')::uuid, left(btrim(coalesce(p->>'reason', '')), 500), me, me, now());
    else
      b := lab_rad.clean_body(p_branch, v_kind, p->'body', p_action = 'approve');
      if p_action = 'approve' and length(btrim(coalesce(p->>'impression', ''))) < 3 then raise exception 'اكتب الخلاصة'; end if;
      if nullif(p->>'template_id', '') is not null and not exists (select 1 from lab_rad.templates where id = (p->>'template_id')::integer and branch_id = p_branch and kind = v_kind) then raise exception 'القالب غير موجود'; end if;
      insert into lab_rad.exam_reports(branch_id, order_id, version, body, impression, recommendation, template_id, reason, written_by) values (p_branch, o.id, v_ver, b, left(btrim(coalesce(p->>'impression', '')), 4000), left(btrim(coalesce(p->>'recommendation', '')), 4000), nullif(p->>'template_id', '')::integer, left(btrim(coalesce(p->>'reason', '')), 500), me)
        on conflict (order_id, version) do update set body = excluded.body, impression = excluded.impression, recommendation = excluded.recommendation, template_id = excluded.template_id, reason = excluded.reason, written_by = excluded.written_by, written_at = now() returning * into r;
      if p_action = 'approve' then update lab_rad.exam_reports set state = 'approved', approved_by = me, approved_at = now() where id = r.id; end if;
    end if;
    if p_action <> 'draft' then update lab_rad.orders set status = 'reported' where id = o.id; perform lab_rad.log(p_branch, me, case when v_ver > 1 then 'report_corrected' else 'report_approved' end, o.id::text, null, jsonb_build_object('version', v_ver), p->>'reason'); end if;
  elsif p_action = 'give' then
    if exists (select 1 from lab_rad.exam_reports where order_id = nullif(p->>'id', '')::uuid and state = 'draft') then raise exception 'التقرير قيد التصحيح. انتظر النسخة الجديدة'; end if;
    perform lab_rad.deliver(p_branch, me, p, (select max(version) from lab_rad.exam_reports where order_id = nullif(p->>'id', '')::uuid and branch_id = p_branch and state = 'approved'));
  elsif p_action in ('template', 'template_end') then
    if nullif(p->>'template_id', '') is not null then
      update lab_rad.templates set ended_by = me, ended_at = now() where id = (p->>'template_id')::integer and branch_id = p_branch and ended_at is null returning * into t; if not found then raise exception 'القالب غير موجود'; end if;
    elsif p_action = 'template_end' then raise exception 'القالب غير موجود'; end if;
    if p_action = 'template' then
      if coalesce(p->>'kind', '') not in ('xray', 'sonar', 'doppler') then raise exception 'اختر نوع الفحص'; end if;
      if length(btrim(coalesce(p->>'name', ''))) < 2 then raise exception 'اكتب اسم القالب'; end if;
      begin insert into lab_rad.templates(branch_id, kind, name, findings, impression, recommendation, added_by) values (p_branch, p->>'kind', btrim(p->>'name'), btrim(coalesce(p->>'findings', '')), btrim(coalesce(p->>'impression', '')), btrim(coalesce(p->>'recommendation', '')), me) returning * into t;
      exception when unique_violation then raise exception 'يوجد قالب بنفس الاسم'; when check_violation then raise exception 'اكتب نص القالب'; end;
    end if;
    perform lab_rad.log(p_branch, me, p_action, t.id::text, null, to_jsonb(t));
  elsif p_action = 'unit' then
    if coalesce(p->>'field', '') not in ('psv', 'edv') then raise exception 'اختر القياس'; end if;
    if btrim(coalesce(p->>'unit', '')) = '' then raise exception 'اكتب الوحدة'; end if;
    update lab_rad.field_units set ended_by = me, ended_at = now() where branch_id = p_branch and field = p->>'field' and ended_at is null;
    begin insert into lab_rad.field_units(branch_id, field, unit, added_by) values (p_branch, p->>'field', btrim(p->>'unit'), me); exception when check_violation then raise exception 'الوحدة أطول من اللازم'; end;
    perform lab_rad.log(p_branch, me, 'field_unit', p->>'field', null, jsonb_build_object('name', p->>'unit'));
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.exams_view(p_branch, p->>'q');
end $$;

revoke all on all functions in schema lab_rad from public, anon, authenticated;
-- grant-decision: lab_rad.end_only
-- grant-decision: lab_rad.exam_report_guard
-- grant-decision: lab_rad.exam_report_json
-- grant-decision: lab_rad.files_json
-- grant-decision: lab_rad.exams_view
-- grant-decision: lab_rad.tie_file
-- grant-decision: lab_rad.clean_body
revoke all on function public.lab_rad_exams(uuid, text), public.lab_rad_exam_act(uuid, text, jsonb) from public, anon;
grant execute on function public.lab_rad_exams(uuid, text), public.lab_rad_exam_act(uuid, text, jsonb) to authenticated;
-- grant-decision: public.lab_rad_exams
-- grant-decision: public.lab_rad_exam_act

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
-- ═════ 20261230330000_lab_rad_quality.sql
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('lab_rad.exams') is null then raise exception 'طبّق الجزء الرابع أولًا'; end if;
  if to_regclass('lab_rad.limits') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.inventory_items') is null or to_regclass('public.inventory_movements') is null or to_regclass('public.inventory_locations') is null or to_regclass('public.inventory_count_lines') is null then raise exception 'المخازن غير موجودة'; end if;
end $$;

alter table lab_rad.settings add column due_alert_days integer check (due_alert_days between 1 and 365), add column use_tolerance numeric(5, 2) check (use_tolerance between 0 and 100);   -- null = not decided: no early alert, no verdict
create table lab_rad.limits (
  id integer generated always as identity primary key, branch_id uuid not null, device_id integer not null, level text not null default '' check (length(level) <= 60),
  low numeric, high numeric, unit text not null default '' check (length(unit) <= 40), added_by uuid not null references public.admins(id), added_at timestamptz not null default now(),
  ended_by uuid references public.admins(id), ended_at timestamptz, end_reason text not null default '' check (length(end_reason) <= 500),
  check (coalesce(low, high) is not null), check (low < high), check ((ended_at is null) = (ended_by is null)), check (ended_at is null or length(btrim(end_reason)) >= 3), unique (id, branch_id),
  foreign key (device_id, branch_id) references lab_rad.devices(id, branch_id)
);
create unique index limits_one on lab_rad.limits(device_id, level) where ended_at is null;
create table lab_rad.readings (
  id bigint generated always as identity primary key, branch_id uuid not null, device_id integer not null, limit_id integer, level text not null default '' check (length(level) <= 60),
  value numeric not null, unit text not null default '', low numeric, high numeric, state text not null check (state in ('in', 'out', 'none')),
  lot text not null default '' check (length(lot) <= 60), action text not null default '' check (length(action) <= 1000), added_by uuid not null references public.admins(id), added_at timestamptz not null default now(),
  check ((state = 'none') = (limit_id is null)), check (state <> 'out' or length(btrim(action)) >= 3),
  foreign key (device_id, branch_id) references lab_rad.devices(id, branch_id), foreign key (limit_id, branch_id) references lab_rad.limits(id, branch_id)
);
create index readings_device on lab_rad.readings(device_id, added_at desc);
create table lab_rad.device_events (
  id bigint generated always as identity primary key, branch_id uuid not null, device_id integer not null, kind text not null check (kind in ('fault', 'preventive', 'calibration')),
  started_at timestamptz not null, back_at timestamptz check (back_at >= started_at), description text not null check (length(btrim(description)) between 3 and 1000), company text not null default '' check (length(company) <= 120),
  next_date date, valid_until date, certificate text not null default '' check (length(certificate) <= 120),
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(), back_by uuid references public.admins(id),
  check ((back_at is null) = (back_by is null)), check (kind = 'fault' or back_at is not null), check (kind = 'preventive' or next_date is null), check (kind = 'calibration' or valid_until is null),
  foreign key (device_id, branch_id) references lab_rad.devices(id, branch_id)
);
create unique index events_one_fault on lab_rad.device_events(device_id) where kind = 'fault' and back_at is null;
create table lab_rad.stores (                                                   -- which stores of this branch the comparison reads
  branch_id uuid not null references lab_rad.settings(branch_id), location_id uuid not null, added_by uuid not null references public.admins(id), added_at timestamptz not null default now(), primary key (branch_id, location_id)
);
create table lab_rad.test_items (
  id integer generated always as identity primary key, branch_id uuid not null, test_id integer not null, item_id uuid not null, quantity numeric not null check (quantity > 0 and quantity < 100000),
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(), ended_by uuid references public.admins(id), ended_at timestamptz,
  check ((ended_at is null) = (ended_by is null)), unique (id, branch_id), foreign key (test_id, branch_id) references lab_rad.tests(id, branch_id)
);
create unique index test_items_one on lab_rad.test_items(test_id, item_id) where ended_at is null;
create table lab_rad.item_uses (
  id bigint generated always as identity primary key, branch_id uuid not null, order_id uuid not null, item_id uuid not null, quantity numeric not null check (quantity <> 0),
  source text not null check (source in ('draw', 'redraw', 'exam', 'repeat', 'fix')), reason text not null default '' check (length(reason) <= 500), added_by uuid not null references public.admins(id), added_at timestamptz not null default now(),
  check (source <> 'fix' or length(btrim(reason)) >= 3), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create index item_uses_month on lab_rad.item_uses(branch_id, added_at);
alter table lab_rad.limits enable row level security;
alter table lab_rad.readings enable row level security;
alter table lab_rad.device_events enable row level security;
alter table lab_rad.stores enable row level security;
alter table lab_rad.test_items enable row level security;
alter table lab_rad.item_uses enable row level security;
revoke all on lab_rad.limits, lab_rad.readings, lab_rad.device_events, lab_rad.stores, lab_rad.test_items, lab_rad.item_uses from public, anon, authenticated;
create trigger end_only before update or delete on lab_rad.limits for each row execute function lab_rad.end_only();
create trigger end_only before update or delete on lab_rad.test_items for each row execute function lab_rad.end_only();
create trigger frozen before update or delete on lab_rad.readings for each row execute function lab_rad.frozen();
create trigger frozen before update or delete on lab_rad.item_uses for each row execute function lab_rad.frozen();
create function lab_rad.event_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'DELETE' then raise exception 'السجل لا يُحذف'; end if;
  if old.back_at is not null or new.back_at is null or (to_jsonb(new) - array['back_at', 'back_by']) <> (to_jsonb(old) - array['back_at', 'back_by']) then raise exception 'السجل لا يُعدَّل'; end if;
  return new;
end $$;
create trigger event_guard before update or delete on lab_rad.device_events for each row execute function lab_rad.event_guard();

-- ───────────────────────── is a device fit for work now? null = yes, else the words ─────────────────────────
create or replace function lab_rad.device_gate(p_device integer) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select case when exists (select 1 from lab_rad.device_events e where e.device_id = d.id and e.kind = 'fault' and e.back_at is null) then 'الجهاز متوقف بسبب عطل مسجل'
    when s.quality_on and d.area = 'lab' and exists (select 1 from lab_rad.limits l where l.device_id = d.id and l.ended_at is null
      and coalesce((select r.state from lab_rad.readings r where r.limit_id = l.id and r.added_at >= lab_rad.day_start() order by r.id desc limit 1), '') <> 'in') then 'لا يبدأ العمل على الجهاز قبل قراءة كنترول مقبولة اليوم' end
  from lab_rad.devices d join lab_rad.settings s on s.branch_id = d.branch_id where d.id = p_device $$;

-- ───────────────────────── what a test uses, written by itself ─────────────────────────
create function lab_rad.use_items(p_branch uuid, p_order uuid, p_source text, p_by uuid) returns void language sql security definer set search_path = pg_catalog, public as $$
  insert into lab_rad.item_uses(branch_id, order_id, item_id, quantity, source, added_by)
    select o.branch_id, o.id, i.item_id, i.quantity, p_source, p_by from lab_rad.orders o join lab_rad.test_items i on i.test_id = o.test_id and i.ended_at is null
     where o.id = p_order and (select supplies_on from lab_rad.settings where branch_id = p_branch) $$;
create function lab_rad.use_trigger() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_table_name = 'samples' then perform lab_rad.use_items(new.branch_id, new.order_id, case when new.attempt > 1 then 'redraw' else 'draw' end, new.collected_by);
  elsif tg_table_name = 'repeats' then perform lab_rad.use_items(new.branch_id, new.order_id, 'repeat', new.added_by);
  elsif old.ended_at is null and new.ended_at is not null then perform lab_rad.use_items(new.branch_id, new.order_id, 'exam', new.ended_by); end if;
  return null;
end $$;
create trigger use_items after insert on lab_rad.samples for each row execute function lab_rad.use_trigger();
create trigger use_items after insert on lab_rad.repeats for each row execute function lab_rad.use_trigger();
create trigger use_items after update of ended_at on lab_rad.exams for each row execute function lab_rad.use_trigger();

-- ───────────────────────── quality ─────────────────────────
create function lab_rad.reading_json(r lab_rad.readings) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when r.id is null then null else jsonb_build_object('id', r.id, 'device_id', r.device_id, 'device', (select name from lab_rad.devices where id = r.device_id), 'level', r.level, 'value', r.value, 'unit', r.unit, 'low', r.low, 'high', r.high, 'state', r.state, 'lot', r.lot, 'action', r.action, 'by', lab_rad.who(r.added_by), 'at', r.added_at) end $$;
create function lab_rad.quality_view(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select lab_rad.base(p_branch) || jsonb_build_object(
    'devices', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'area', d.area, 'lab_unit', d.lab_unit, 'stop', lab_rad.device_gate(d.id),
        'limits', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'level', l.level, 'low', l.low, 'high', l.high, 'unit', l.unit, 'by', lab_rad.who(l.added_by), 'at', l.added_at,
            'today', lab_rad.reading_json((select r from lab_rad.readings r where r.limit_id = l.id and r.added_at >= lab_rad.day_start() order by r.id desc limit 1))) order by l.level), '[]') from lab_rad.limits l where l.device_id = d.id and l.ended_at is null),
        'old_limits', (select coalesce(jsonb_agg(jsonb_build_object('level', l.level, 'low', l.low, 'high', l.high, 'unit', l.unit, 'by', lab_rad.who(l.added_by), 'at', l.added_at, 'ended_by', lab_rad.who(l.ended_by), 'ended_at', l.ended_at, 'reason', l.end_reason) order by l.id desc), '[]') from lab_rad.limits l where l.device_id = d.id and l.ended_at is not null),
        'last', lab_rad.reading_json((select r from lab_rad.readings r where r.device_id = d.id and r.added_at >= lab_rad.day_start() order by r.id desc limit 1))) order by d.sort, d.name), '[]') from lab_rad.devices d where d.branch_id = p_branch and d.active and d.area in ('lab', 'fridge')),
    'log', (select coalesce(jsonb_agg(lab_rad.reading_json(r) order by r.id desc), '[]') from (select * from lab_rad.readings where branch_id = p_branch order by id desc limit 60) r),
    'month', (select jsonb_build_object('drawn', count(*), 'rejected', count(*) filter (where rejected_at is not null)) from lab_rad.samples where branch_id = p_branch and collected_at >= date_trunc('month', now() at time zone 'Africa/Cairo') at time zone 'Africa/Cairo')) $$;
create function public.lab_rad_quality(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view', 'quality_on'); return lab_rad.quality_view(p_branch); end $$;
create function public.lab_rad_quality_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; d lab_rad.devices; l lab_rad.limits; v numeric; s text;
begin
  me := lab_rad.access(p_branch, case when p_action in ('limit', 'limit_end') then 'approve' else 'quality' end, 'quality_on'); p := coalesce(p, '{}');
  select * into d from lab_rad.devices where id = nullif(p->>'device_id', '')::integer and branch_id = p_branch and area in ('lab', 'fridge') and active; if not found then raise exception 'اختر الجهاز أو الثلاجة'; end if;
  if nullif(p->>'limit_id', '') is not null then select * into l from lab_rad.limits where id = (p->>'limit_id')::integer and device_id = d.id and ended_at is null; if not found then raise exception 'الحد غير سارٍ'; end if; end if;
  if p_action = 'reading' then
    v := lab_rad.num(p->>'value', 'القراءة تُكتب بالأرقام'); if v is null then raise exception 'اكتب القراءة'; end if;
    if l.id is null and exists (select 1 from lab_rad.limits where device_id = d.id and ended_at is null) then raise exception 'اختر مستوى الكنترول'; end if;
    s := case when l.id is null then 'none' when v < l.low or v > l.high then 'out' else 'in' end;
    if s = 'out' and length(btrim(coalesce(p->>'action', ''))) < 3 then raise exception 'القراءة خارج الحد. اكتب الإجراء الذي تم'; end if;
    insert into lab_rad.readings(branch_id, device_id, limit_id, level, value, unit, low, high, state, lot, action, added_by)
      values (p_branch, d.id, l.id, coalesce(l.level, left(btrim(coalesce(p->>'level', '')), 60)), v, coalesce(l.unit, ''), l.low, l.high, s, left(btrim(coalesce(p->>'lot', '')), 60), left(btrim(coalesce(p->>'action', '')), 1000), me);
    perform lab_rad.log(p_branch, me, 'reading', d.id::text, null, jsonb_build_object('name', d.name, 'value', v, 'state', s));
  elsif p_action in ('limit', 'limit_end') then
    if l.id is not null then
      if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب التغيير'; end if;
      update lab_rad.limits set ended_by = me, ended_at = now(), end_reason = left(btrim(p->>'reason'), 500) where id = l.id;
    elsif p_action = 'limit_end' then raise exception 'الحد غير سارٍ'; end if;
    if p_action = 'limit' then
      if d.area = 'lab' and btrim(coalesce(p->>'level', '')) = '' then raise exception 'اكتب مستوى الكنترول'; end if;
      begin insert into lab_rad.limits(branch_id, device_id, level, low, high, unit, added_by) values (p_branch, d.id, btrim(coalesce(p->>'level', '')), lab_rad.num(p->>'low', 'الحد يُكتب بالأرقام'), lab_rad.num(p->>'high', 'الحد يُكتب بالأرقام'), btrim(coalesce(p->>'unit', '')), me);
      exception when unique_violation then raise exception 'يوجد حد سارٍ لهذا المستوى'; when check_violation then raise exception 'اكتب حدًا واحدًا على الأقل، والأدنى أقل من الأعلى'; end;
    end if;
    perform lab_rad.log(p_branch, me, p_action, d.id::text, null, jsonb_build_object('name', d.name, 'low', p->>'low', 'high', p->>'high'), p->>'reason');
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.quality_view(p_branch);
end $$;

-- ───────────────────────── faults, maintenance, calibration ─────────────────────────
create function lab_rad.devices_view(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select lab_rad.base(p_branch) || jsonb_build_object('alert_days', (select due_alert_days from lab_rad.settings where branch_id = p_branch), 'today', (now() at time zone 'Africa/Cairo')::date,
    'devices', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'area', d.area, 'lab_unit', d.lab_unit,
        'fault', (select jsonb_build_object('id', e.id, 'at', e.started_at, 'description', e.description, 'company', e.company) from lab_rad.device_events e where e.device_id = d.id and e.kind = 'fault' and e.back_at is null),
        'last_ppm', (select max(e.back_at) from lab_rad.device_events e where e.device_id = d.id and e.kind = 'preventive'),
        'next', (select e.next_date from lab_rad.device_events e where e.device_id = d.id and e.kind = 'preventive' order by e.back_at desc, e.id desc limit 1),
        'valid_until', (select e.valid_until from lab_rad.device_events e where e.device_id = d.id and e.kind = 'calibration' order by e.back_at desc, e.id desc limit 1),
        'down_minutes', (select coalesce(round(sum(extract(epoch from (coalesce(e.back_at, now()) - greatest(e.started_at, now() - interval '365 days'))) / 60)), 0) from lab_rad.device_events e where e.device_id = d.id and e.kind = 'fault' and coalesce(e.back_at, now()) > now() - interval '365 days'),
        'events', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'kind', e.kind, 'started_at', e.started_at, 'back_at', e.back_at, 'description', e.description, 'company', e.company, 'next_date', e.next_date, 'valid_until', e.valid_until, 'certificate', e.certificate, 'by', lab_rad.who(e.added_by), 'back_by', lab_rad.who(e.back_by)) order by e.started_at desc, e.id desc), '[]') from lab_rad.device_events e where e.device_id = d.id)) order by d.sort, d.name), '[]')
      from lab_rad.devices d where d.branch_id = p_branch and d.active)) $$;
create function public.lab_rad_devices(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view', 'devices_on'); return lab_rad.devices_view(p_branch); end $$;
create function public.lab_rad_device_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := lab_rad.access(p_branch, 'device', 'devices_on'); d lab_rad.devices; a timestamptz; b timestamptz; n integer; k text;
begin
  p := coalesce(p, '{}');
  foreach k in array array['started_at', 'back_at'] loop if coalesce(p->>k, '') <> '' and p->>k !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d$' then raise exception 'راجع التاريخ والوقت'; end if; end loop;
  foreach k in array array['next_date', 'valid_until'] loop if coalesce(p->>k, '') <> '' and p->>k !~ '^\d{4}-\d\d-\d\d$' then raise exception 'راجع التاريخ'; end if; end loop;
  a := nullif(p->>'started_at', '')::timestamp at time zone 'Africa/Cairo'; b := nullif(p->>'back_at', '')::timestamp at time zone 'Africa/Cairo';
  if a > now() or b > now() then raise exception 'الوقت لم يأتِ بعد'; end if;
  if p_action = 'alert' then
    if coalesce(p->>'days', '') !~ '^\d{0,3}$' then raise exception 'اكتب عدد الأيام بالأرقام'; end if;
    begin update lab_rad.settings set due_alert_days = nullif(p->>'days', '')::integer, updated_by = me, updated_at = now() where branch_id = p_branch; exception when check_violation then raise exception 'عدد الأيام من 1 إلى 365'; end;
    perform lab_rad.log(p_branch, me, 'due_alert', p_branch::text, null, jsonb_build_object('days', p->>'days'));
    return lab_rad.devices_view(p_branch);
  end if;
  select * into d from lab_rad.devices where id = nullif(p->>'device_id', '')::integer and branch_id = p_branch for update; if not found then raise exception 'اختر الجهاز'; end if;
  if p_action = 'event' then
    if coalesce(p->>'kind', '') not in ('fault', 'preventive', 'calibration') then raise exception 'اختر النوع'; end if;
    if length(btrim(coalesce(p->>'description', ''))) < 3 then raise exception 'اكتب الوصف'; end if;
    if a is null then raise exception 'اكتب وقت البداية'; end if;
    if p->>'kind' <> 'fault' and b is null then raise exception 'اكتب وقت العودة للعمل'; end if;
    if p->>'kind' = 'calibration' and coalesce(p->>'valid_until', '') = '' then raise exception 'اكتب تاريخ انتهاء الشهادة'; end if;
    begin insert into lab_rad.device_events(branch_id, device_id, kind, started_at, back_at, back_by, description, company, next_date, valid_until, certificate, added_by)
      values (p_branch, d.id, p->>'kind', a, b, case when b is not null then me end, left(btrim(p->>'description'), 1000), left(btrim(coalesce(p->>'company', '')), 120), case when p->>'kind' = 'preventive' then nullif(p->>'next_date', '')::date end,
        case when p->>'kind' = 'calibration' then nullif(p->>'valid_until', '')::date end, case when p->>'kind' = 'calibration' then left(btrim(coalesce(p->>'certificate', '')), 120) else '' end, me);
    exception when unique_violation then raise exception 'يوجد عطل مفتوح لهذا الجهاز'; when check_violation then raise exception 'وقت العودة بعد وقت البداية'; end;
    perform lab_rad.log(p_branch, me, 'device_event', d.id::text, null, jsonb_build_object('name', d.name, 'kind', p->>'kind'));
  elsif p_action = 'back' then
    if b is null then raise exception 'اكتب وقت العودة للعمل'; end if;
    begin update lab_rad.device_events set back_at = b, back_by = me where device_id = d.id and kind = 'fault' and back_at is null; get diagnostics n = row_count; exception when check_violation then raise exception 'وقت العودة بعد وقت البداية'; end;
    if n = 0 then raise exception 'لا يوجد عطل مفتوح'; end if;
    perform lab_rad.log(p_branch, me, 'device_back', d.id::text, null, jsonb_build_object('name', d.name));
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.devices_view(p_branch);
end $$;

-- ───────────────────────── what the tests use, against what left the stores ─────────────────────────
-- only items that have moved in a store of this branch are offered or shown: the list of items is shared, the stores are not
create function lab_rad.branch_items(p_branch uuid) returns setof uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select distinct m.item_id from public.inventory_movements m join public.inventory_locations l on l.id = m.location_id where l.branch_id = p_branch $$;
create function lab_rad.supplies_view(p_branch uuid, p_month text) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with mm as (select (case when p_month ~ '^\d{4}-(0[1-9]|1[0-2])$' then p_month || '-01' else to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM') || '-01' end)::date d),
  w as (select d, d::timestamp at time zone 'Africa/Cairo' a, (d + interval '1 month')::timestamp at time zone 'Africa/Cairo' b from mm),
  st as (select s.location_id from lab_rad.stores s join public.inventory_locations l on l.id = s.location_id and l.branch_id = p_branch where s.branch_id = p_branch),
  u as (select item_id, sum(quantity) used, coalesce(sum(quantity) filter (where source in ('redraw', 'repeat')), 0) again from lab_rad.item_uses, w where branch_id = p_branch and added_at >= w.a and added_at < w.b group by item_id),
  ids as (select item_id from u union select item_id from lab_rad.test_items where branch_id = p_branch and ended_at is null)
  select lab_rad.base(p_branch) || jsonb_build_object('month', (select to_char(d, 'YYYY-MM') from w), 'tolerance', (select use_tolerance from lab_rad.settings where branch_id = p_branch),
    'tests', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'kind', t.kind, 'items', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'item_id', i.item_id, 'name', x.name, 'unit', x.base_unit, 'quantity', trim_scale(i.quantity), 'by', lab_rad.who(i.added_by), 'at', i.added_at) order by x.name), '[]') from lab_rad.test_items i join public.inventory_items x on x.id = i.item_id where i.test_id = t.id and i.ended_at is null)) order by t.sort, t.name), '[]') from lab_rad.tests t where t.branch_id = p_branch and t.active),
    'stores', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'on', exists (select 1 from st where st.location_id = l.id)) order by l.name), '[]') from public.inventory_locations l where l.branch_id = p_branch and l.active),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'unit', x.base_unit) order by x.name), '[]') from public.inventory_items x where x.active and x.id in (select lab_rad.branch_items(p_branch))),
    'compare', (select coalesce(jsonb_agg(jsonb_build_object('item_id', x.id, 'name', x.name, 'unit', x.base_unit, 'used', trim_scale(coalesce(u.used, 0)), 'again', trim_scale(coalesce(u.again, 0)),
        'left', case when exists (select 1 from st) then (select trim_scale(coalesce(-sum(m.quantity_delta), 0)) from public.inventory_movements m, w where m.item_id = x.id and m.location_id in (select location_id from st) and m.movement_type in ('issue', 'sale', 'waste', 'expired', 'count_adjustment') and m.occurred_at >= w.a and m.occurred_at < w.b) end,
        'counted_at', (select max(c.approved_at) from public.inventory_count_sessions c join public.inventory_count_lines n on n.session_id = c.id, w where n.item_id = x.id and c.location_id in (select location_id from st) and c.status = 'approved' and c.approved_at >= w.a and c.approved_at < w.b)) order by x.name), '[]')
      from ids join public.inventory_items x on x.id = ids.item_id left join u on u.item_id = x.id),
    'uses', (select coalesce(jsonb_agg(jsonb_build_object('order_id', z.order_id, 'item_id', z.item_id, 'item', x.name, 'unit', x.base_unit, 'quantity', trim_scale(z.quantity), 'source', z.source, 'reason', z.reason, 'test', t.name, 'patient', p.full_name, 'by', lab_rad.who(z.added_by), 'at', z.added_at) order by z.id desc), '[]')
      from (select i.* from lab_rad.item_uses i, w where i.branch_id = p_branch and i.added_at >= w.a and i.added_at < w.b order by i.id desc limit 60) z join public.inventory_items x on x.id = z.item_id join lab_rad.orders o on o.id = z.order_id join lab_rad.tests t on t.id = o.test_id join public.patients p on p.id = o.patient_id and p.branch_id = p_branch)) $$;
create function public.lab_rad_supplies(p_branch uuid, p_month text default '') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view', 'supplies_on'); return lab_rad.supplies_view(p_branch, p_month); end $$;
create function public.lab_rad_supply_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := lab_rad.access(p_branch, 'supply', 'supplies_on'); v numeric; i lab_rad.test_items; n integer; v_name text;
begin
  p := coalesce(p, '{}');
  if p_action in ('item', 'item_end') then
    if not exists (select 1 from lab_rad.tests where id = nullif(p->>'test_id', '')::integer and branch_id = p_branch) then raise exception 'الفحص غير موجود'; end if;
    v := lab_rad.num(p->>'quantity', 'الكمية تُكتب بالأرقام');
    if p_action = 'item' and (v is null or v <= 0) then raise exception 'اكتب الكمية'; end if;
    update lab_rad.test_items set ended_by = me, ended_at = now() where test_id = (p->>'test_id')::integer and item_id = nullif(p->>'item_id', '')::uuid and ended_at is null; get diagnostics n = row_count;
    select name into v_name from public.inventory_items where id = nullif(p->>'item_id', '')::uuid and id in (select lab_rad.branch_items(p_branch));
    if p_action = 'item_end' and n = 0 then raise exception 'الصنف غير موجود في مكونات الفحص'; end if;
    if p_action = 'item' then
      if v_name is null then raise exception 'اختر صنفًا من مخازن هذا الفرع'; end if;
      begin insert into lab_rad.test_items(branch_id, test_id, item_id, quantity, added_by) values (p_branch, (p->>'test_id')::integer, (p->>'item_id')::uuid, v, me); exception when check_violation then raise exception 'راجع الكمية'; end;
    end if;
    perform lab_rad.log(p_branch, me, p_action, p->>'test_id', null, jsonb_build_object('name', v_name, 'quantity', v));
  elsif p_action = 'store' then
    if not exists (select 1 from public.inventory_locations where id = nullif(p->>'location_id', '')::uuid and branch_id = p_branch) then raise exception 'المخزن ليس من مخازن هذا الفرع'; end if;
    if (p->>'on')::boolean then insert into lab_rad.stores(branch_id, location_id, added_by) values (p_branch, (p->>'location_id')::uuid, me) on conflict do nothing; else delete from lab_rad.stores where branch_id = p_branch and location_id = (p->>'location_id')::uuid; end if;
    perform lab_rad.log(p_branch, me, 'store', p->>'location_id', null, jsonb_build_object('name', (select name from public.inventory_locations where id = (p->>'location_id')::uuid), 'on', p->'on'));
  elsif p_action = 'tolerance' then
    v := lab_rad.num(p->>'percent', 'النسبة تُكتب بالأرقام'); begin update lab_rad.settings set use_tolerance = v, updated_by = me, updated_at = now() where branch_id = p_branch; exception when check_violation or numeric_value_out_of_range then raise exception 'النسبة من 0 إلى 100'; end;
    perform lab_rad.log(p_branch, me, 'tolerance', p_branch::text, null, jsonb_build_object('percent', v));
  elsif p_action = 'fix' then
    v := lab_rad.num(p->>'quantity', 'الكمية تُكتب بالأرقام'); if v is null or v < 0 then raise exception 'اكتب الكمية الفعلية'; end if;
    if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب التعديل'; end if;
    if not exists (select 1 from lab_rad.item_uses where branch_id = p_branch and order_id = nullif(p->>'order_id', '')::uuid and item_id = nullif(p->>'item_id', '')::uuid) then raise exception 'السجل غير موجود'; end if;
    perform 1 from lab_rad.orders where id = (p->>'order_id')::uuid for update;
    v := v - (select sum(quantity) from lab_rad.item_uses where order_id = (p->>'order_id')::uuid and item_id = (p->>'item_id')::uuid); if v = 0 then raise exception 'الكمية لم تتغيّر'; end if;
    insert into lab_rad.item_uses(branch_id, order_id, item_id, quantity, source, reason, added_by) values (p_branch, (p->>'order_id')::uuid, (p->>'item_id')::uuid, v, 'fix', left(btrim(p->>'reason'), 500), me);
    perform lab_rad.log(p_branch, me, 'use_fixed', p->>'order_id', null, jsonb_build_object('change', v), p->>'reason');
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.supplies_view(p_branch, p->>'month');
end $$;

revoke all on all functions in schema lab_rad from public, anon, authenticated;
-- grant-decision: lab_rad.event_guard
-- grant-decision: lab_rad.device_gate
-- grant-decision: lab_rad.use_items
-- grant-decision: lab_rad.use_trigger
-- grant-decision: lab_rad.reading_json
-- grant-decision: lab_rad.quality_view
-- grant-decision: lab_rad.devices_view
-- grant-decision: lab_rad.branch_items
-- grant-decision: lab_rad.supplies_view
revoke all on function public.lab_rad_quality(uuid), public.lab_rad_quality_act(uuid, text, jsonb), public.lab_rad_devices(uuid), public.lab_rad_device_act(uuid, text, jsonb), public.lab_rad_supplies(uuid, text), public.lab_rad_supply_act(uuid, text, jsonb) from public, anon;
grant execute on function public.lab_rad_quality(uuid), public.lab_rad_quality_act(uuid, text, jsonb), public.lab_rad_devices(uuid), public.lab_rad_device_act(uuid, text, jsonb), public.lab_rad_supplies(uuid, text), public.lab_rad_supply_act(uuid, text, jsonb) to authenticated;
-- grant-decision: public.lab_rad_quality
-- grant-decision: public.lab_rad_quality_act
-- grant-decision: public.lab_rad_devices
-- grant-decision: public.lab_rad_device_act
-- grant-decision: public.lab_rad_supplies
-- grant-decision: public.lab_rad_supply_act

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
-- ═════ 20261230340000_lab_rad_outside.sql
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('lab_rad.limits') is null then raise exception 'طبّق الجزء الخامس أولًا'; end if;
  if to_regclass('lab_rad.outside_sends') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_labs.service_cost(uuid)') is null or to_regclass('clinic_labs.price_versions') is null or to_regclass('public.pricing_services') is null then raise exception 'أسعار المعمل المتعاقد معه غير موجودة'; end if;
end $$;

alter table lab_rad.settings add column lab_mode text check (lab_mode in ('inside', 'outside')), add column outside_lab text check (length(btrim(outside_lab)) between 2 and 120);
alter table lab_rad.settings add constraint settings_outside_named check (lab_mode is distinct from 'outside' or outside_lab is not null);
create table lab_rad.test_services (                                            -- default branch only: which of our priced services this test is
  test_id integer primary key, branch_id uuid not null, service_id uuid not null references public.pricing_services(id), set_by uuid not null references public.admins(id), set_at timestamptz not null default now(),
  foreign key (test_id, branch_id) references lab_rad.tests(id, branch_id)
);
create table lab_rad.outside_costs (                                            -- the other branches: the agreed cost per test, with history
  id integer generated always as identity primary key, branch_id uuid not null, test_id integer not null, cost numeric(14, 2) not null check (cost >= 0),
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(), ended_by uuid references public.admins(id), ended_at timestamptz, check ((ended_at is null) = (ended_by is null)),
  foreign key (test_id, branch_id) references lab_rad.tests(id, branch_id)
);
create unique index outside_costs_one on lab_rad.outside_costs(test_id) where ended_at is null;
create table lab_rad.outside_sends (
  sample_id uuid primary key references lab_rad.samples(id), branch_id uuid not null, order_id uuid not null, lab_name text not null, carrier text not null check (length(btrim(carrier)) between 2 and 120),
  sent_by uuid not null references public.admins(id), sent_at timestamptz not null default now(), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create table lab_rad.outside_arrivals (
  order_id uuid primary key, branch_id uuid not null, file_id uuid not null, critical boolean not null, critical_text text not null default '' check (length(critical_text) <= 500),
  told_name text not null default '', told_role text check (told_role in ('doctor', 'emergency', 'nursing')), told_at timestamptz, method text check (method in ('phone', 'in_person', 'other')), read_back boolean,
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(),
  check (not critical or (length(btrim(critical_text)) >= 2 and length(btrim(told_name)) between 2 and 120 and told_role is not null and told_at is not null and method is not null and read_back is not null)),
  foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create table lab_rad.outside_approvals (                                        -- written once, by another person than the one who recorded the arrival
  order_id uuid primary key references lab_rad.outside_arrivals(order_id), branch_id uuid not null, approved_by uuid not null references public.admins(id), approved_at timestamptz not null default now(),
  note text not null default '' check (length(note) <= 1000), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
alter table lab_rad.outside_approvals enable row level security;
alter table lab_rad.test_services enable row level security;
alter table lab_rad.outside_costs enable row level security;
alter table lab_rad.outside_sends enable row level security;
alter table lab_rad.outside_arrivals enable row level security;
revoke all on lab_rad.test_services, lab_rad.outside_costs, lab_rad.outside_sends, lab_rad.outside_arrivals, lab_rad.outside_approvals from public, anon, authenticated;
create trigger end_only before update or delete on lab_rad.outside_costs for each row execute function lab_rad.end_only();
create trigger frozen before update or delete on lab_rad.outside_sends for each row execute function lab_rad.frozen();
create trigger frozen before update or delete on lab_rad.outside_arrivals for each row execute function lab_rad.frozen();
create trigger frozen before update or delete on lab_rad.outside_approvals for each row execute function lab_rad.frozen();

create or replace function lab_rad.route(p_branch uuid) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare m text := (select lab_mode from lab_rad.settings where branch_id = p_branch);
begin if m is null then raise exception 'نوع المعمل في هذا الفرع لم يُحدَّد بعد. يحدده السوبر أدمن من الإعداد'; end if; return m; end $$;
create or replace function lab_rad.base(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('now', now(), 'me', public.my_admin_id(), 'branch', jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', s.color), 'setup_mode', s.setup_mode, 'lab_mode', s.lab_mode, 'lab_name', s.outside_lab,
    'lab_ways', jsonb_build_object('inside', s.lab_mode is distinct from 'outside' or exists (select 1 from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id where o.branch_id = p_branch and t.kind = 'lab' and o.route = 'inside' and o.status in ('collected', 'rejected', 'received', 'entered')),
      'outside', s.lab_mode = 'outside' or exists (select 1 from lab_rad.orders o where o.branch_id = p_branch and o.route = 'outside' and (o.status in ('waiting', 'collected', 'rejected', 'started') or (o.status = 'reported' and not exists (select 1 from lab_rad.outside_approvals x where x.order_id = o.id))))),
    'parts', (select jsonb_object_agg(k, v) from jsonb_each(to_jsonb(s)) e(k, v) where k like '%\_on'),
    'can', (select jsonb_object_agg(a, lab_rad.may(p_branch, a)) from unnest(array['setup', 'order', 'sample', 'result', 'sign', 'approve', 'exam', 'report', 'tests', 'quality', 'device', 'supply']) a))
  from lab_rad.settings s join clinic_finance.branch_list l on l.id = s.branch_id where s.branch_id = p_branch $$;

-- ───────────────────────── sending and receiving ─────────────────────────
create function lab_rad.outside_view(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select lab_rad.base(p_branch) || jsonb_build_object('orders', (select coalesce(jsonb_agg(lab_rad.order_json(o) || jsonb_build_object('sample', lab_rad.sample_json(o.id), 'files', lab_rad.files_json(o.id),
      'sent', (select jsonb_build_object('lab', x.lab_name, 'carrier', x.carrier, 'at', x.sent_at, 'by', lab_rad.who(x.sent_by)) from lab_rad.outside_sends x join lab_rad.samples s on s.id = x.sample_id where x.order_id = o.id and s.rejected_at is null),
      'arrived', (select jsonb_build_object('at', a.added_at, 'by', lab_rad.who(a.added_by), 'critical', a.critical, 'critical_text', a.critical_text, 'told_name', a.told_name, 'told_role', a.told_role, 'told_at', a.told_at, 'read_back', a.read_back, 'mine', a.added_by = public.my_admin_id()) from lab_rad.outside_arrivals a where a.order_id = o.id),
      'approved', (select jsonb_build_object('at', y.approved_at, 'by', lab_rad.who(y.approved_by), 'note', y.note) from lab_rad.outside_approvals y where y.order_id = o.id))
      order by exists (select 1 from lab_rad.outside_approvals y where y.order_id = o.id), (o.status <> 'reported'), (o.priority <> 'emergency'), o.created_at), '[]')
    from lab_rad.orders o where o.branch_id = p_branch and o.route = 'outside' and (o.status in ('collected', 'started') or (o.status = 'reported' and not exists (select 1 from lab_rad.outside_approvals y where y.order_id = o.id and y.approved_at <= now() - interval '7 days'))))) $$;
create function public.lab_rad_outside(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view', 'lab_on'); return lab_rad.outside_view(p_branch); end $$;
create function public.lab_rad_outside_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := lab_rad.access(p_branch, case when p_action = 'approve' then 'sign' else 'sample' end, 'lab_on'); o lab_rad.orders; s lab_rad.samples; v_told timestamptz; c boolean;
begin
  p := coalesce(p, '{}');
  select * into o from lab_rad.orders where id = nullif(p->>'id', '')::uuid and branch_id = p_branch and route = 'outside' for update; if not found then raise exception 'الطلب غير موجود'; end if;
  select * into s from lab_rad.samples where order_id = o.id and rejected_at is null;
  if p_action = 'send' then
    if o.status <> 'collected' then raise exception 'العينة ليست جاهزة للإرسال'; end if;
    if length(btrim(coalesce(p->>'carrier', ''))) < 2 then raise exception 'اكتب اسم من استلم العينة لنقلها'; end if;
    insert into lab_rad.outside_sends(sample_id, branch_id, order_id, lab_name, carrier, sent_by) select s.id, p_branch, o.id, coalesce(outside_lab, 'معمل خارجي'), left(btrim(p->>'carrier'), 120), me from lab_rad.settings where branch_id = p_branch;
    update lab_rad.orders set status = 'started' where id = o.id; perform lab_rad.log(p_branch, me, 'sample_sent', o.id::text, null, jsonb_build_object('sample', s.code, 'name', p->>'carrier'));
  elsif p_action = 'lab_rejected' then
    if o.status <> 'started' then raise exception 'العينة لم تُرسل بعد'; end if;
    update lab_rad.orders set status = 'collected' where id = o.id; perform public.lab_rad_sample_act(p_branch, 'reject', p);
  elsif p_action = 'arrive' then
    if o.status <> 'started' then raise exception 'العينة لم تُرسل بعد'; end if;
    if jsonb_typeof(p->'critical') is distinct from 'boolean' then raise exception 'اختر إذا كان في النتيجة قيمة حرجة'; end if; c := (p->>'critical')::boolean;
    if c then
      if length(btrim(coalesce(p->>'critical_text', ''))) < 2 then raise exception 'اكتب القيمة الحرجة كما في النتيجة'; end if;
      if length(btrim(coalesce(p->>'told_name', ''))) < 2 or coalesce(p->>'told_role', '') not in ('doctor', 'emergency', 'nursing') or coalesce(p->>'method', '') not in ('phone', 'in_person', 'other') or jsonb_typeof(p->'read_back') is distinct from 'boolean' or coalesce(p->>'told_at', '') !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d$'
        then raise exception 'سجّل التبليغ كاملًا: الاسم والصفة والوقت والطريقة وإعادة القراءة'; end if;
      v_told := (p->>'told_at')::timestamp at time zone 'Africa/Cairo'; if v_told > now() then raise exception 'وقت التبليغ لم يأتِ بعد'; end if;
    end if;
    perform lab_rad.tie_file(p_branch, me, o.id, nullif(p->>'file_id', '')::uuid, 'lab_result');
    insert into lab_rad.outside_arrivals(order_id, branch_id, file_id, critical, critical_text, told_name, told_role, told_at, method, read_back, added_by)
      values (o.id, p_branch, (p->>'file_id')::uuid, c, case when c then left(btrim(p->>'critical_text'), 500) else '' end, case when c then left(btrim(p->>'told_name'), 120) else '' end, case when c then p->>'told_role' end, v_told, case when c then p->>'method' end, case when c then (p->>'read_back')::boolean end, me);
    update lab_rad.orders set status = 'reported' where id = o.id; perform lab_rad.log(p_branch, me, 'outside_arrived', o.id::text, null, jsonb_build_object('critical', c, 'name', p->>'told_name'));
  elsif p_action = 'approve' then
    if o.status <> 'reported' then raise exception 'النتيجة لم تصل بعد'; end if;
    if exists (select 1 from lab_rad.outside_approvals where order_id = o.id) then raise exception 'اعتُمدت النتيجة من قبل'; end if;
    if (select added_by from lab_rad.outside_arrivals where order_id = o.id) = me then raise exception 'من سجّل وصول النتيجة لا يعتمدها'; end if;
    insert into lab_rad.outside_approvals(order_id, branch_id, approved_by, note) values (o.id, p_branch, me, left(btrim(coalesce(p->>'note', '')), 1000));
    perform lab_rad.log(p_branch, me, 'outside_approved', o.id::text, null, null, p->>'note');
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.outside_view(p_branch);
end $$;

-- ───────────────────────── the setting and its prices: the super admin ─────────────────────────
create function lab_rad.mode_view(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare own boolean := (select is_default from public.branch_settings where branch_id = p_branch);
begin
  return lab_rad.base(p_branch) || jsonb_build_object('priced_here', coalesce(own, false),
    'labs', case when own then (select coalesce(jsonb_agg(distinct lab_name), '[]') from clinic_labs.price_versions) else '[]' end,
    'services', case when own then (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name), '[]') from public.pricing_services where active and category in ('التحاليل', 'باقي التحاليل')) else '[]' end,
    'tests', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'code', t.code, 'service_id', case when own then x.service_id end, 'service', case when own then v.name end,
        'cost', case when own then clinic_labs.service_cost(x.service_id) else (select c.cost from lab_rad.outside_costs c where c.test_id = t.id and c.ended_at is null) end, 'sale', case when own then v.base_price end,
        'history', case when own then '[]' else (select coalesce(jsonb_agg(jsonb_build_object('cost', c.cost, 'by', lab_rad.who(c.added_by), 'at', c.added_at, 'ended_at', c.ended_at) order by c.id desc), '[]') from lab_rad.outside_costs c where c.test_id = t.id) end) order by t.sort, t.name), '[]')
      from lab_rad.tests t left join lab_rad.test_services x on x.test_id = t.id left join public.pricing_services v on v.id = x.service_id where t.branch_id = p_branch and t.kind = 'lab' and t.active));
end $$;
create function public.lab_rad_mode(p_branch uuid, p_action text default 'view', p jsonb default '{}') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := lab_rad.access(p_branch, 'setup'); s lab_rad.settings; own boolean := (select is_default from public.branch_settings where branch_id = p_branch); v numeric; t lab_rad.tests;
begin
  p := coalesce(p, '{}');
  if p_action = 'view' then null;
  elsif p_action = 'mode' then
    if coalesce(p->>'mode', '') not in ('inside', 'outside') then raise exception 'اختر نوع المعمل'; end if;
    if p->>'mode' = 'outside' and length(btrim(coalesce(p->>'lab', ''))) < 2 then raise exception 'اكتب اسم المعمل المتعاقد معه'; end if;
    select * into s from lab_rad.settings where branch_id = p_branch for update;
    update lab_rad.settings set lab_mode = p->>'mode', outside_lab = case when p->>'mode' = 'outside' then left(btrim(p->>'lab'), 120) else outside_lab end, updated_by = me, updated_at = now() where branch_id = p_branch;
    perform lab_rad.log(p_branch, me, 'lab_mode', p_branch::text, jsonb_build_object('mode', s.lab_mode, 'lab', s.outside_lab), jsonb_build_object('mode', p->>'mode', 'name', p->>'lab'));
  elsif p_action in ('cost', 'service') then
    select * into t from lab_rad.tests where id = nullif(p->>'test_id', '')::integer and branch_id = p_branch and kind = 'lab'; if not found then raise exception 'الفحص غير موجود'; end if;
    if p_action = 'service' then
      if not coalesce(own, false) or not exists (select 1 from public.pricing_services where id = nullif(p->>'service_id', '')::uuid and active) then raise exception 'اختر الخدمة من قائمة أسعار هذا الفرع'; end if;
      insert into lab_rad.test_services(test_id, branch_id, service_id, set_by) values (t.id, p_branch, (p->>'service_id')::uuid, me) on conflict (test_id) do update set service_id = excluded.service_id, set_by = excluded.set_by, set_at = now();
    else
      if coalesce(own, false) then raise exception 'سعر المعمل في هذا الفرع يأتي من «ربط أسعار المعمل»'; end if;
      v := lab_rad.num(p->>'cost', 'السعر يُكتب بالأرقام'); if v is null or v < 0 then raise exception 'اكتب السعر'; end if;
      update lab_rad.outside_costs set ended_by = me, ended_at = now() where test_id = t.id and ended_at is null;
      insert into lab_rad.outside_costs(branch_id, test_id, cost, added_by) values (p_branch, t.id, v, me);
    end if;
    perform lab_rad.log(p_branch, me, 'outside_price', t.id::text, null, jsonb_build_object('name', t.name));   -- the log is read by the staff: no amount in it
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.mode_view(p_branch);
end $$;

revoke all on all functions in schema lab_rad from public, anon, authenticated;
-- grant-decision: lab_rad.route
-- grant-decision: lab_rad.base
-- grant-decision: lab_rad.outside_view
-- grant-decision: lab_rad.mode_view
revoke all on function public.lab_rad_outside(uuid), public.lab_rad_outside_act(uuid, text, jsonb), public.lab_rad_mode(uuid, text, jsonb) from public, anon;
grant execute on function public.lab_rad_outside(uuid), public.lab_rad_outside_act(uuid, text, jsonb), public.lab_rad_mode(uuid, text, jsonb) to authenticated;
-- grant-decision: public.lab_rad_outside
-- grant-decision: public.lab_rad_outside_act
-- grant-decision: public.lab_rad_mode

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
-- ───────── the checks: invented accounts @invalid.test and invented patients ─────────
insert into who(k) values ('manager'), ('tech'), ('raddoc'), ('radtech'), ('nobody'), ('clinic');
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'lr-' || k || left(u::text, 8) || '@invalid.test', now(), now() from who;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || k, 'lr-' || k || left(u::text, 8) || '@invalid.test', 'nursing', true from who;
insert into public.admin_branches(admin_id, branch_id) select a, case when k = 'clinic' then '00000000-0000-4000-8000-000000000002'::uuid else 'b0000000-0000-4000-8000-000000000002'::uuid end from who on conflict do nothing;
insert into dry(step, ok, actual) select 'the module is off when applied', not bool_or(enabled or lab_on or radiology_on or quality_on or devices_on or supplies_on), count(*)::text from lab_rad.settings;
insert into dry(step, ok, actual) select 'every table: branch_id, row security, the wall, no client right', bool_and(c.relrowsecurity and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'branch_id' and a.attnotnull)
    and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall') and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') and not has_table_privilege('anon', c.oid, 'select,insert,update,delete')), count(*)::text
  from pg_class c where c.relnamespace = 'lab_rad'::regnamespace and c.relkind = 'r';
insert into dry(step, ok, actual) select 'inside functions closed to clients, the doors closed to visitors', bool_and(case when n.nspname = 'lab_rad' then not has_function_privilege('authenticated', p.oid, 'execute') else has_function_privilege('authenticated', p.oid, 'execute') end
    and not has_function_privilege('anon', p.oid, 'execute')), count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'lab_rad' or p.proname like 'lab\_rad%';
do $$
declare zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; sw constant uuid := '00000000-0000-4000-8000-000000000002'; pz uuid; ps uuid; r jsonb; t integer; o uuid; c text;
begin
  perform pg_temp.me((select u from who where k = 'tech')); insert into dry(step, ok) values ('off: refused and not listed', pg_temp.refused(format('select public.lab_rad_home(%L)', zm)) and public.lab_rad_branches() = '[]');
  update lab_rad.settings set enabled = true, lab_on = true, radiology_on = true, quality_on = true, devices_on = true, supplies_on = true where branch_id = zm;
  insert into dry(step, ok) values ('no lab order before the way is chosen', pg_temp.refused(format('select lab_rad.route(%L)', zm), 'لم يُحدَّد')); update lab_rad.settings set lab_mode = 'inside' where branch_id = zm;
  insert into lab_rad.staff(branch_id, admin_id, duty, added_by) select zm, a, case k when 'manager' then 'lab_manager' when 'tech' then 'lab_tech' when 'raddoc' then 'rad_doctor' else 'rad_tech' end, a from who where k in ('manager', 'tech', 'raddoc', 'radtech');
  perform pg_temp.me(null);   -- a signed-in hospital account would have the clinics' patient stamped with its own branch
  insert into public.patients(full_name, phone, age, gender, branch_id, created_by) values ('مريض تجربة معمل زمزم', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, 'male', zm, (select a from who where k = 'tech')) returning id into pz;
  insert into public.patients(full_name, phone, age, gender, branch_id, created_by) values ('مريض تجربة معمل سونو', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, 'male', sw, (select a from who where k = 'tech')) returning id into ps;
  insert into keep values ('patient', pz::text);
  foreach c in array array['nobody', 'clinic'] loop perform pg_temp.me((select u from who where k = c));
    insert into dry(step, ok) values ('refused, no data: ' || c, pg_temp.refused(format('select public.lab_rad_samples(%L)', zm)) and pg_temp.refused(format('select public.lab_rad_patients(%L, %L)', zm, 'مريض')) and public.lab_rad_branches() = '[]'); end loop;
  perform pg_temp.me(null); insert into dry(step, ok) values ('refused: no account', pg_temp.refused(format('select public.lab_rad_samples(%L)', zm)));
  perform pg_temp.me((select u from who where k = 'manager'));
  insert into dry(step, ok) values ('the module does not exist for the clinics', pg_temp.refused(format('select public.lab_rad_samples(%L)', sw)));
  r := public.lab_rad_setup(zm, 'test', '{"kind":"lab","lab_unit":"chemistry","name":"فحص تجربة","code":"ZZ-1"}'); t := (r->'tests'->0->>'id')::int; insert into keep values ('test', t::text);
  perform pg_temp.me((select u from who where k = 'tech'));
  insert into dry(step, ok, actual) select 'the search finds this branch only, without a phone', jsonb_array_length(x) = 1 and not x->0 ? 'phone', jsonb_array_length(x)::text from public.lab_rad_patients(zm, 'مريض تجربة معمل') x;
  insert into dry(step, ok) values ('a patient of the clinics cannot be ordered for', pg_temp.refused(format('select public.lab_rad_sample_act(%L, %L, %L)', zm, 'order', jsonb_build_object('patient_id', ps, 'test_ids', jsonb_build_array(t), 'source', 'clinics', 'payer', 'cash')), 'اختر المريض'));
  r := public.lab_rad_sample_act(zm, 'order', jsonb_build_object('patient_id', pz, 'test_ids', jsonb_build_array(t), 'source', 'clinics', 'payer', 'cash', 'age_value', 30, 'age_unit', 'year', 'sex', 'male'));
  o := (r->'orders'->0->>'id')::uuid; insert into keep values ('order', o::text);
  r := public.lab_rad_sample_act(zm, 'collect', jsonb_build_object('id', o)); c := r->'orders'->0->'sample'->>'code';
  insert into dry(step, ok, actual) values ('a wrong label number is not received', pg_temp.refused(format('select public.lab_rad_sample_act(%L, %L, %L)', zm, 'receive', jsonb_build_object('id', o, 'code', 'x')), 'لا يطابق'), c);
  r := public.lab_rad_sample_act(zm, 'receive', jsonb_build_object('id', o, 'code', c)); insert into dry(step, ok) values ('drawn and received, kept as a test', r->'orders'->0->>'status' = 'received' and (select is_test from lab_rad.orders where id = o));
  perform pg_temp.me(null);
end $$;
do $$   -- results: no range → no judgement; the notice before approval; two people; nothing approved changes
declare zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; o uuid := (select v from keep where k = 'order'); t integer := (select v from keep where k = 'test'); r jsonb; a integer; res uuid; val bigint;
begin
  insert into dry(step, ok, actual) select 'no range, indicator or unit comes with the module', (select count(*) from lab_rad.ranges) + (select count(*) from lab_rad.analytes) = 0, null;
  perform pg_temp.me((select u from who where k = 'manager')); r := public.lab_rad_ranges(zm, 'analyte', jsonb_build_object('test_id', t, 'name', 'مؤشر تجربة', 'kind', 'number')); a := (r->'analytes'->0->>'id')::int;
  perform pg_temp.me((select u from who where k = 'tech'));
  r := public.lab_rad_result_act(zm, 'enter', jsonb_build_object('id', o, 'by_hand', true, 'values', jsonb_build_array(jsonb_build_object('analyte_id', a, 'value', '5'))));
  insert into dry(step, ok, actual) values ('a value without a range has no judgement', r->'orders'->0->'result'->'values'->0->>'flag' = 'none', r->'orders'->0->'result'->'values'->0->>'flag'); res := (r->'orders'->0->'result'->>'id')::uuid;
  insert into dry(step, ok) values ('a technician neither approves nor writes a range', pg_temp.refused(format('select public.lab_rad_result_act(%L, %L, %L)', zm, 'approve', jsonb_build_object('result_id', res))) and pg_temp.refused(format('select public.lab_rad_ranges(%L, %L, %L)', zm, 'range', jsonb_build_object('test_id', t))));
  perform pg_temp.me((select u from who where k = 'manager')); perform public.lab_rad_ranges(zm, 'range', jsonb_build_object('test_id', t, 'analyte_id', a, 'sex', 'any', 'low', '1', 'high', '2', 'crit_high', '4'));
  insert into dry(step, ok) values ('a range written after the value: saved again before approval', pg_temp.refused(format('select public.lab_rad_result_act(%L, %L, %L)', zm, 'approve', jsonb_build_object('result_id', res)), 'تغيّر المدى'));
  perform pg_temp.me((select u from who where k = 'tech')); r := public.lab_rad_result_act(zm, 'enter', jsonb_build_object('id', o, 'by_hand', true, 'values', jsonb_build_array(jsonb_build_object('analyte_id', a, 'value', '5'))));
  res := (r->'orders'->0->'result'->>'id')::uuid; val := (r->'orders'->0->'result'->'values'->0->>'id')::bigint;
  perform pg_temp.me((select u from who where k = 'manager')); insert into dry(step, ok) values ('a critical value waits for its notice', pg_temp.refused(format('select public.lab_rad_result_act(%L, %L, %L)', zm, 'approve', jsonb_build_object('result_id', res)), 'توثيق تبليغ'));
  perform pg_temp.me((select u from who where k = 'tech')); perform public.lab_rad_result_act(zm, 'notice', jsonb_build_object('value_id', val, 'told_name', 'د. تجربة', 'told_role', 'doctor', 'told_at', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI'), 'method', 'phone', 'read_back', true));
  perform pg_temp.me((select u from who where k = 'manager')); r := public.lab_rad_result_act(zm, 'approve', jsonb_build_object('result_id', res)); insert into dry(step, ok) values ('approved by another person', r->'orders'->0->>'status' = 'approved');
  insert into dry(step, ok) values ('an approved result cannot change, whoever writes', pg_temp.refused(format('update lab_rad.results set note = %L where id = %L', 'x', res), 'لا تُعدَّل') and pg_temp.refused(format('delete from lab_rad.result_values where id = %s', val), 'لا يُحذف'));
  insert into dry(step, ok) values ('a correction needs a reason', pg_temp.refused(format('select public.lab_rad_result_act(%L, %L, %L)', zm, 'enter', jsonb_build_object('id', o, 'by_hand', true, 'values', '[]'::jsonb)), 'سبب التصحيح'));
  perform pg_temp.me(null);
end $$;
do $$   -- reports
declare zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; o uuid := (select v from keep where k = 'order'); r jsonb;
begin
  perform pg_temp.me((select u from who where k = 'tech')); r := public.lab_rad_report_act(zm, 'give', jsonb_build_object('id', o, 'version', 1, 'given_to', 'patient', 'name', 'مريض تجربة'));
  insert into dry(step, ok) values ('a hand-over keeps the version and cannot change', (r->'orders'->0->'deliveries'->0->>'version')::int = 1 and pg_temp.refused(format('update lab_rad.deliveries set name = %L', 'x'), 'لا يُعدَّل')); perform pg_temp.me(null);
end $$;
do $$   -- radiology
declare zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; pz uuid := (select v from keep where k = 'patient'); t integer; o uuid; r jsonb; doc uuid := (select a from who where k = 'raddoc');
begin
  insert into dry(step, ok) select 'no ready text or unit comes with the module', (select count(*) from lab_rad.templates) + (select count(*) from lab_rad.field_units) = 0;
  perform pg_temp.me((select u from who where k = 'raddoc')); r := public.lab_rad_setup(zm, 'test', '{"kind":"sonar","name":"سونار تجربة","code":"ZZ-2"}'); select (x->>'id')::int into t from jsonb_array_elements(r->'tests') x where x->>'code' = 'ZZ-2';
  perform pg_temp.me((select u from who where k = 'radtech')); r := public.lab_rad_exam_act(zm, 'order', jsonb_build_object('patient_id', pz, 'test_ids', jsonb_build_array(t), 'source', 'clinics', 'payer', 'cash')); o := (r->'orders'->0->>'id')::uuid;
  perform public.lab_rad_exam_act(zm, 'start', jsonb_build_object('id', o, 'doctor_id', doc)); r := public.lab_rad_exam_act(zm, 'end', jsonb_build_object('id', o, 'prints', '1')); insert into dry(step, ok) values ('the exam has its times', r->'orders'->0->'exam'->>'ended_at' is not null);
  insert into dry(step, ok) values ('the technician writes no report', pg_temp.refused(format('select public.lab_rad_exam_act(%L, %L, %L)', zm, 'approve', jsonb_build_object('id', o))));
  perform pg_temp.me((select u from who where k = 'raddoc')); insert into dry(step, ok) values ('an unfinished report is not approved', pg_temp.refused(format('select public.lab_rad_exam_act(%L, %L, %L)', zm, 'approve', jsonb_build_object('id', o, 'impression', 'خلاصة تجربة')), 'كل عضو'));
  r := public.lab_rad_exam_act(zm, 'approve', jsonb_build_object('id', o, 'impression', 'خلاصة تجربة', 'body', jsonb_build_object('organs', (select jsonb_agg(jsonb_build_object('key', k, 'state', 'normal')) from unnest(array['liver', 'gallbladder', 'spleen', 'kidneys', 'pelvis', 'obstetrics']) k))));
  insert into dry(step, ok) values ('approved, and then frozen', r->'orders'->0->>'status' = 'reported' and pg_temp.refused(format('update lab_rad.exam_reports set impression = %L where order_id = %L', 'x', o), 'لا يُعدَّل')); perform pg_temp.me(null);
end $$;
do $$   -- quality, devices, supplies
declare zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; r jsonb; d integer; l integer; mv bigint := (select count(*) from public.inventory_movements);
begin
  insert into dry(step, ok) select 'no limit, period or quantity comes with the module', (select count(*) from lab_rad.limits) + (select count(*) from lab_rad.test_items) = 0 and not exists (select 1 from lab_rad.settings where due_alert_days is not null or use_tolerance is not null);
  perform pg_temp.me((select u from who where k = 'manager')); r := public.lab_rad_setup(zm, 'device', '{"area":"lab","lab_unit":"chemistry","name":"جهاز تجربة زز"}'); select (x->>'id')::int into d from jsonb_array_elements(r->'devices') x where x->>'name' = 'جهاز تجربة زز';
  perform public.lab_rad_quality_act(zm, 'limit', jsonb_build_object('device_id', d, 'level', 'مستوى تجربة', 'low', '1', 'high', '2')); select id into l from lab_rad.limits where device_id = d;
  insert into dry(step, ok) values ('no work before an accepted reading of today', lab_rad.device_gate(d) is not null); perform pg_temp.me((select u from who where k = 'tech'));
  insert into dry(step, ok) values ('a reading outside the limits needs an action', pg_temp.refused(format('select public.lab_rad_quality_act(%L, %L, %L)', zm, 'reading', jsonb_build_object('device_id', d, 'limit_id', l, 'value', '9')), 'اكتب الإجراء'));
  perform public.lab_rad_quality_act(zm, 'reading', jsonb_build_object('device_id', d, 'limit_id', l, 'value', '1.5')); insert into dry(step, ok) values ('then the device is ready', lab_rad.device_gate(d) is null);
  perform pg_temp.me((select u from who where k = 'manager')); r := public.lab_rad_device_act(zm, 'event', jsonb_build_object('device_id', d, 'kind', 'fault', 'started_at', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI'), 'description', 'عطل تجربة'));
  insert into dry(step, ok) values ('a fault stops it', lab_rad.device_gate(d) like '%عطل%'); r := public.lab_rad_supplies(zm); insert into dry(step, ok, actual) values ('the stores are read, nothing moved', (select count(*) from public.inventory_movements) = mv, jsonb_array_length(r->'items')::text); perform pg_temp.me(null);
end $$;
do $$   -- inside or outside
declare zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; pz uuid := (select v from keep where k = 'patient'); t integer := (select v from keep where k = 'test'); o uuid; r jsonb; me uuid := gen_random_uuid(); a uuid := gen_random_uuid();
begin
  perform pg_temp.me((select u from who where k = 'manager')); insert into dry(step, ok) values ('the lab manager does not see the setting or its prices', pg_temp.refused(format('select public.lab_rad_mode(%L)', zm)));
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (me, 'authenticated', 'authenticated', 'lr-sa' || left(me::text, 8) || '@invalid.test', now(), now()); insert into public.admins(id, user_id, name, email, role, active) values (a, me, 'حساب تجربة إدارة', 'lr-sa' || left(me::text, 8) || '@invalid.test', 'super_admin', true);
  perform pg_temp.me(me); r := public.lab_rad_mode(zm, 'mode', '{"mode":"outside","lab":"معمل تجربة"}'); insert into dry(step, ok) values ('the hospital sees none of the clinics'' prices', r->'services' = '[]' and r->'labs' = '[]' and not (r->>'priced_here')::boolean);
  insert into dry(step, ok) values ('a super admin approves nothing without the duty', pg_temp.refused(format('select public.lab_rad_result_act(%L, %L, %L)', zm, 'approve', '{}')));
  perform pg_temp.me((select u from who where k = 'tech')); r := public.lab_rad_sample_act(zm, 'order', jsonb_build_object('patient_id', pz, 'test_ids', jsonb_build_array(t), 'source', 'clinics', 'payer', 'cash')); select (x->>'id')::uuid into o from jsonb_array_elements(r->'orders') x where x->>'status' = 'waiting';
  perform public.lab_rad_sample_act(zm, 'collect', jsonb_build_object('id', o)); r := public.lab_rad_outside_act(zm, 'send', jsonb_build_object('id', o, 'carrier', 'مندوب تجربة')); insert into dry(step, ok) values ('the sample went out', r->'orders'->0->'sent'->>'lab' = 'معمل تجربة');
  insert into dry(step, ok) values ('a file of nobody is not a result', pg_temp.refused(format('select public.lab_rad_outside_act(%L, %L, %L)', zm, 'arrive', jsonb_build_object('id', o, 'critical', false, 'file_id', gen_random_uuid())), 'ليس من ملف')); perform pg_temp.me(null);
end $$;
-- ═════ back: 20261230340000_lab_rad_outside.sql
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from lab_rad.outside_sends x join lab_rad.orders o on o.id = x.order_id where not o.is_test) then raise exception 'توجد عينات حقيقية أُرسلت: احفظها أولًا'; end if; end $$;
drop function public.lab_rad_outside(uuid), public.lab_rad_outside_act(uuid, text, jsonb), public.lab_rad_mode(uuid, text, jsonb);
drop function lab_rad.outside_view(uuid), lab_rad.mode_view(uuid);
create or replace function lab_rad.base(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('now', now(), 'me', public.my_admin_id(), 'branch', jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', s.color), 'setup_mode', s.setup_mode,
    'parts', (select jsonb_object_agg(k, v) from jsonb_each(to_jsonb(s)) e(k, v) where k like '%\_on'),
    'can', (select jsonb_object_agg(a, lab_rad.may(p_branch, a)) from unnest(array['setup', 'order', 'sample', 'result', 'sign', 'approve', 'exam', 'report', 'tests', 'quality', 'device', 'supply']) a))
  from lab_rad.settings s join clinic_finance.branch_list l on l.id = s.branch_id where s.branch_id = p_branch $$;
create or replace function lab_rad.route(p_branch uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$ select 'inside'::text $$;
revoke all on function lab_rad.base(uuid), lab_rad.route(uuid) from public, anon, authenticated;
drop table lab_rad.outside_approvals, lab_rad.outside_arrivals, lab_rad.outside_sends, lab_rad.outside_costs, lab_rad.test_services;
update lab_rad.orders set route = 'inside', status = 'collected' where route = 'outside' and status = 'started';
alter table lab_rad.settings drop constraint settings_outside_named, drop column lab_mode, drop column outside_lab;
notify pgrst, 'reload schema';
-- <<< rollback <<<
-- ═════ back: 20261230330000_lab_rad_quality.sql
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.lab_rad_outside(uuid)') is not null then raise exception 'ارجع في الأجزاء الأحدث أولًا'; end if;
  if exists (select 1 from lab_rad.settings s where not s.setup_mode and (exists (select 1 from lab_rad.readings r where r.branch_id = s.branch_id) or exists (select 1 from lab_rad.device_events e where e.branch_id = s.branch_id))) then raise exception 'توجد قراءات أو أعطال حقيقية: احفظها أولًا'; end if;
end $$;
drop function public.lab_rad_quality(uuid), public.lab_rad_quality_act(uuid, text, jsonb), public.lab_rad_devices(uuid), public.lab_rad_device_act(uuid, text, jsonb), public.lab_rad_supplies(uuid, text), public.lab_rad_supply_act(uuid, text, jsonb);
drop trigger use_items on lab_rad.samples; drop trigger use_items on lab_rad.repeats; drop trigger use_items on lab_rad.exams;
drop function lab_rad.quality_view(uuid), lab_rad.reading_json(lab_rad.readings), lab_rad.devices_view(uuid), lab_rad.supplies_view(uuid, text), lab_rad.branch_items(uuid), lab_rad.use_trigger(), lab_rad.use_items(uuid, uuid, text, uuid);
create or replace function lab_rad.device_gate(p_device integer) returns text language sql stable security definer set search_path = pg_catalog, public as $$ select null::text $$;
revoke all on function lab_rad.device_gate(integer) from public, anon, authenticated;
drop table lab_rad.item_uses, lab_rad.test_items, lab_rad.stores, lab_rad.device_events, lab_rad.readings, lab_rad.limits;
drop function lab_rad.event_guard();
alter table lab_rad.settings drop column due_alert_days, drop column use_tolerance;
notify pgrst, 'reload schema';
-- <<< rollback <<<
-- ═════ back: 20261230320000_lab_rad_radiology.sql
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.lab_rad_quality(uuid)') is not null then raise exception 'ارجع في الأجزاء الأحدث أولًا'; end if;
  if exists (select 1 from lab_rad.exams x join lab_rad.orders o on o.id = x.order_id where not o.is_test) then raise exception 'توجد فحوصات أشعة حقيقية: احفظها أولًا'; end if;
end $$;
drop function public.lab_rad_exams(uuid, text), public.lab_rad_exam_act(uuid, text, jsonb);
drop function lab_rad.exams_view(uuid, text), lab_rad.exam_report_json(lab_rad.exam_reports), lab_rad.files_json(uuid), lab_rad.tie_file(uuid, uuid, uuid, uuid, text), lab_rad.clean_body(uuid, text, jsonb, boolean);
drop table lab_rad.exam_reports, lab_rad.field_units, lab_rad.templates, lab_rad.order_files, lab_rad.repeats, lab_rad.exams;
drop function lab_rad.end_only(), lab_rad.exam_report_guard();
update lab_rad.orders set status = 'waiting' where status in ('started', 'ended', 'reported');
notify pgrst, 'reload schema';
-- <<< rollback <<<
-- ═════ back: 20261230315000_lab_rad_reports.sql
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.lab_rad_exams(uuid,text)') is not null then raise exception 'ارجع في الأجزاء الأحدث أولًا'; end if;
  if exists (select 1 from lab_rad.deliveries d join lab_rad.orders o on o.id = d.order_id where not o.is_test) then raise exception 'توجد تقارير حقيقية سُلّمت: احفظها أولًا'; end if;
end $$;
drop function public.lab_rad_reports(uuid, text), public.lab_rad_report_act(uuid, text, jsonb);
drop function lab_rad.reports_view(uuid, text), lab_rad.deliver(uuid, uuid, jsonb, integer), lab_rad.deliveries_json(uuid);
drop table lab_rad.deliveries;
notify pgrst, 'reload schema';
-- <<< rollback <<<
-- ═════ back: 20261230310000_lab_rad_results.sql
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.lab_rad_reports(uuid,text)') is not null then raise exception 'ارجع في الأجزاء الأحدث أولًا'; end if;
  if exists (select 1 from lab_rad.results r join lab_rad.orders o on o.id = r.order_id where not o.is_test) then raise exception 'توجد نتائج حقيقية: احفظها أولًا'; end if;
end $$;
drop function public.lab_rad_results(uuid), public.lab_rad_result_act(uuid, text, jsonb), public.lab_rad_ranges(uuid, text, jsonb);
drop function lab_rad.results_view(uuid), lab_rad.result_json(lab_rad.results), lab_rad.range_json(lab_rad.ranges), lab_rad.device_gate(integer), lab_rad.judge(text, numeric, lab_rad.ranges), lab_rad.fit(integer, lab_rad.orders), lab_rad.days(numeric, text);
drop table lab_rad.critical_notices, lab_rad.result_values, lab_rad.results, lab_rad.ranges, lab_rad.analytes;
drop function lab_rad.frozen(), lab_rad.value_guard(), lab_rad.range_guard();
update lab_rad.orders set status = 'received' where status in ('entered', 'approved');
notify pgrst, 'reload schema';
-- <<< rollback <<<
-- ═════ back: 20261230300000_lab_rad_samples.sql
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.lab_rad_results(uuid)') is not null then raise exception 'ارجع في الأجزاء الأحدث أولًا'; end if;
  if exists (select 1 from lab_rad.orders where not is_test) then raise exception 'توجد طلبات حقيقية: احفظها أولًا'; end if;
end $$;
drop function public.lab_rad_branches(), public.lab_rad_home(uuid), public.lab_rad_samples(uuid), public.lab_rad_patients(uuid, text), public.lab_rad_log(uuid), public.lab_rad_sample_act(uuid, text, jsonb), public.lab_rad_setup(uuid, text, jsonb);
drop schema lab_rad cascade;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry(step, ok, actual) select 'after the rollbacks everything is as before', (select h from was) = (select md5(string_agg(x, '|' order by x)) from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'lab_rad') and n.nspname !~ '^pg_' and p.proname not like 'lab\_rad%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'lab_rad') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'lab_rad'
    union all select 'p' || p.polrelid::regclass::text || p.polname || coalesce(pg_get_expr(p.polqual, p.polrelid), '') || coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') from pg_policy p) q) and to_regnamespace('lab_rad') is null, null;
select n, step as "check", ok, actual as detail from dry order by ok nulls first, n;
rollback;
