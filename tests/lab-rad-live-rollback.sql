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
  duty text not null check (duty in ('lab_tech', 'lab_manager', 'rad_tech', 'rad_doctor', 'device_officer', 'storekeeper')),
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
      when 'approve' then array['lab_manager']                                 -- the second signature, ranges and critical limits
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
    'can', (select jsonb_object_agg(a, lab_rad.may(p_branch, a)) from unnest(array['setup', 'order', 'sample', 'result', 'approve', 'exam', 'report', 'tests', 'quality', 'device', 'supply']) a))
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
    if coalesce(p->>'duty', '') not in ('lab_tech', 'lab_manager', 'rad_tech', 'rad_doctor', 'device_officer', 'storekeeper') then raise exception 'اختر الدور'; end if;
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
  insert into lab_rad.staff(branch_id, admin_id, duty, added_by) select zm, a, case k when 'manager' then 'lab_manager' when 'tech' then 'lab_tech' when 'raddoc' then 'rad_doctor' else 'rad_tech' end, a from who where k in ('manager', 'tech', 'raddoc', 'radtech');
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
