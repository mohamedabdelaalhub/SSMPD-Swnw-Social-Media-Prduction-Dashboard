-- What this does: a dry run of 20261229100000_zamzam_bed_board.sql on the live server. It creates the Zamzam bed board, tries it with invented accounts and invented
-- patients, runs the rollback, and compares everything outside the new schema before and after. ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified.
-- Run as postgres. No real patient or account is read out. Output: ONE table, FAILURES FIRST.
-- tests/zamzam-bed-board-sql.cjs fails when the two bodies here differ from the files, and runs this file on PGlite.
begin;
savepoint beds_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select (select md5(string_agg(x, '|' order by x)) from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'inpatient') and n.nspname !~ '^pg_' and p.proname not like 'inpatient\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'inpatient') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'inpatient'
    union all select 'p' || p.polrelid::regclass::text || p.polname || coalesce(pg_get_expr(p.polqual, p.polrelid), '') || coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') from pg_policy p
    union all select 'r' || md5(coalesce(string_agg(r::text, '' order by r.id), '')) from clinic_reception.rooms r) q) h;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regnamespace('inpatient') is not null or to_regprocedure('public.inpatient_board(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.my_admin_id()') is null or to_regprocedure('public.has_role(text)') is null or to_regprocedure('public.can_see_branch(uuid)') is null
     or to_regprocedure('public.patient_branch_ok(uuid)') is null or to_regclass('public.branch_settings') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'patients' and column_name = 'branch_id')
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_people' and table_name = 'people' and column_name = 'branch_id')
    then raise exception 'مكونات الفروع أو أرشيف المرضى مش موجودة'; end if;
  if not exists (select 1 from public.branch_settings where branch_id = 'b0000000-0000-4000-8000-000000000002' and doc_prefix = 'ZM' and not is_default)
    then raise exception 'فرع زمزم مش موجود'; end if;
end $$;

create schema inpatient;
revoke all on schema inpatient from public, anon, authenticated;

-- ───────────────────────── tables ─────────────────────────
create table inpatient.settings (
  branch_id uuid primary key references public.inventory_branches(id),
  inpatient_on boolean not null default false,                                 -- THE switch: this branch has inpatient
  color text check (color ~ '^#[0-9A-Fa-f]{6}$'),                              -- the branch's colour for its filled buttons; null = the page's own
  setup_mode boolean not null default true,                                   -- «وضع التجهيز»
  cleaning_minutes integer not null default 60 check (cleaning_minutes between 5 and 1440),
  lapse_minutes integer not null default 120 check (lapse_minutes between 15 and 1440),          -- units with auto_lapse only (the ward)
  reserve_minutes integer not null default 180 check (reserve_minutes between 0 and 1440),
  alert_minutes integer not null default 15 check (alert_minutes between 1 and 720),             -- 15 is an example in the picture, not a rule
  day_case_minutes integer not null default 600 check (day_case_minutes between 30 and 1440),
  ready_before text not null default 'reserved' check (ready_before in ('reserved', 'arrival')), -- the bed must be clean before the next booking turns reserved / before its arrival
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now(),
  check (alert_minutes < lapse_minutes)
);
create table inpatient.units (
  id integer generated always as identity primary key,
  branch_id uuid not null references inpatient.settings(branch_id),
  code text not null, name text not null check (length(btrim(name)) between 2 and 60),
  counted boolean not null default true,                                       -- false = operating and recovery rooms, shown apart
  auto_lapse boolean not null default false,                                   -- true = the ward only
  sort integer not null default 50,
  unique (branch_id, code), unique (branch_id, name), unique (id, branch_id)
);
create table inpatient.rooms (
  id integer generated always as identity primary key,
  branch_id uuid not null, unit_id integer not null, name text not null check (length(btrim(name)) between 1 and 60),
  unique (unit_id, name), unique (id, unit_id), foreign key (unit_id, branch_id) references inpatient.units(id, branch_id)
);
create table inpatient.beds (
  id integer generated always as identity primary key,
  branch_id uuid not null, unit_id integer not null, room_id integer,
  name text not null check (length(btrim(name)) between 1 and 60),
  kind text not null default 'normal' check (kind in ('normal', 'capsule', 'operating_room', 'recovery')),
  active boolean not null default true,
  stop_reason text check (stop_reason in ('maintenance', 'infection', 'other')), stop_note text not null default '',
  sort integer not null default 50,
  check (active = (stop_reason is null)),
  unique (unit_id, name), unique (id, branch_id),
  foreign key (unit_id, branch_id) references inpatient.units(id, branch_id), foreign key (room_id, unit_id) references inpatient.rooms(id, unit_id)
);
create table inpatient.bookings (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null, bed_id integer not null, patient_id uuid not null references public.patients(id),
  kind text not null default 'stay' check (kind in ('stay', 'day_case')), procedure_name text not null default '' check (length(procedure_name) <= 200),
  arrive_at timestamptz not null, until_at timestamptz not null check (until_at > arrive_at),
  doctor text not null check (length(btrim(doctor)) between 2 and 120),
  source text not null check (source in ('doctor', 'entity', 'sales', 'direct')), source_name text not null default '' check (length(source_name) <= 120),
  payer text not null check (payer in ('cash', 'insurance', 'entity')),
  status text not null default 'booked' check (status in ('booked', 'arrived', 'cancelled', 'lapsed')),
  is_test boolean not null,
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  closed_by uuid references public.admins(id), closed_at timestamptz,
  cancel_reason text check (cancel_reason in ('patient', 'postponed', 'other_bed', 'other')), cancel_note text not null default '' check (length(cancel_note) <= 500),
  accounts_agreed boolean,
  check (source = 'direct' or length(btrim(source_name)) >= 2),
  check ((status = 'booked') = (closed_at is null)),
  check (status <> 'cancelled' or (cancel_reason is not null and accounts_agreed is not null and closed_by is not null and (cancel_reason <> 'other' or length(btrim(cancel_note)) >= 3))),
  foreign key (bed_id, branch_id) references inpatient.beds(id, branch_id),
  constraint bookings_no_overlap exclude using gist (int4range(bed_id, bed_id, '[]') with &&, tstzrange(arrive_at, until_at) with &&) where (status = 'booked')
);
create index bookings_bed on inpatient.bookings(bed_id) where status = 'booked';
create table inpatient.stays (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references inpatient.settings(branch_id), booking_id uuid unique references inpatient.bookings(id),
  patient_id uuid not null references public.patients(id),
  kind text not null check (kind in ('stay', 'day_case')), procedure_name text not null default '' check (length(procedure_name) <= 200),
  started_at timestamptz not null, expected_end timestamptz not null check (expected_end > started_at), ended_at timestamptz check (ended_at >= started_at),
  doctor text not null, source text not null, source_name text not null default '', payer text not null,
  order_reviewed boolean not null,                                             -- «أمر الدخول»: false is kept and shown, it does not stop an arrival
  is_test boolean not null, created_by uuid not null references public.admins(id), created_at timestamptz not null default now(), unique (id, branch_id)
);
create unique index stays_one_open_per_patient on inpatient.stays(patient_id) where ended_at is null;
-- where the patient lies: one row per bed, a move closes one and opens the next
create table inpatient.stay_beds (
  id bigint generated always as identity primary key,
  branch_id uuid not null, stay_id uuid not null, bed_id integer not null,
  started_at timestamptz not null, ended_at timestamptz check (ended_at >= started_at),
  move_reason text not null default '' check (length(move_reason) <= 500), created_by uuid not null references public.admins(id),
  foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id), foreign key (bed_id, branch_id) references inpatient.beds(id, branch_id),
  constraint stay_beds_no_overlap exclude using gist (int4range(bed_id, bed_id, '[]') with &&, tstzrange(started_at, ended_at) with &&)
);
create unique index stay_beds_one_open_per_bed on inpatient.stay_beds(bed_id) where ended_at is null;
create unique index stay_beds_one_open_per_stay on inpatient.stay_beds(stay_id) where ended_at is null;
create table inpatient.cleanings (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null, bed_id integer not null, cause text not null check (cause in ('left', 'moved')),
  started_at timestamptz not null, due_at timestamptz not null,
  nursing_name text, nursing_by uuid references public.admins(id), nursing_at timestamptz,
  supervision_name text, supervision_by uuid references public.admins(id), supervision_at timestamptz,
  ended_at timestamptz,
  check (ended_at is null or (nursing_at is not null and supervision_at is not null)),   -- free only after BOTH
  foreign key (bed_id, branch_id) references inpatient.beds(id, branch_id)
);
create unique index cleanings_one_open_per_bed on inpatient.cleanings(bed_id) where ended_at is null;
create table inpatient.audit (
  id bigint generated always as identity primary key,
  branch_id uuid not null references inpatient.settings(branch_id), at timestamptz not null default now(), actor_id uuid references public.admins(id),   -- null = by itself
  action text not null, object_id text not null, bed_id integer, before jsonb, after jsonb, reason text not null default ''
);
create index audit_recent on inpatient.audit(branch_id, id desc);

alter table inpatient.settings enable row level security;
alter table inpatient.units enable row level security;
alter table inpatient.rooms enable row level security;
alter table inpatient.beds enable row level security;
alter table inpatient.bookings enable row level security;
alter table inpatient.stays enable row level security;
alter table inpatient.stay_beds enable row level security;
alter table inpatient.cleanings enable row level security;
alter table inpatient.audit enable row level security;
revoke all on inpatient.settings, inpatient.units, inpatient.rooms, inpatient.beds, inpatient.bookings, inpatient.stays, inpatient.stay_beds, inpatient.cleanings, inpatient.audit
  from public, anon, authenticated;

-- ───────────────────────── who ─────────────────────────
-- THE one place for roles. Missing today (no such role exists): admission office, inpatient reception, inpatient nursing for this branch, internal supervision.
-- When a role is added, it gets its line here: e.g.  or (p_action in ('view','book','arrive','cancel','move','day_case') and public.has_role('inpatient_reception'))
create function inpatient.may(p_action text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.has_role('super_admin') or (p_action <> 'setup' and public.has_role('general_manager'))
      -- admission office:     or (p_action in ('view','book','arrive','cancel','move','day_case','beds') and public.has_role('…'))
      -- inpatient reception:  or (p_action in ('view','book','arrive','cancel','move','day_case') and public.has_role('…'))
      -- nursing:              or (p_action in ('view','clean_nursing') and public.has_role('…'))
      -- internal supervision: or (p_action in ('view','clean_supervision') and public.has_role('…'))
$$;
create function inpatient.access(p_branch uuid, p_action text) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if p_branch is null or not public.can_see_branch(p_branch) or not exists (select 1 from inpatient.settings where branch_id = p_branch and inpatient_on)
    then raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  if not inpatient.may(p_action) then raise exception 'ليس لديك صلاحية على أسرّة المستشفى' using errcode = '42501'; end if;
  -- names of patients: the same rule as the archive (the picked branch, and no financial manager)
  if not public.patient_branch_ok(p_branch) then raise exception 'اختر المستشفى من «الفرع» أعلى الشاشة' using errcode = '42501'; end if;
  return me;
end $$;

create function inpatient.log(p_branch uuid, p_actor uuid, p_action text, p_object text, p_bed integer, p_before jsonb, p_after jsonb, p_reason text default '') returns void
language sql security definer set search_path = pg_catalog, public as $$
  insert into inpatient.audit(branch_id, actor_id, action, object_id, bed_id, before, after, reason) values (p_branch, p_actor, p_action, p_object, p_bed, p_before, p_after, coalesce(p_reason, '')) $$;
create function inpatient.hm(p timestamptz) returns text language sql stable set search_path = pg_catalog as $$ select to_char(p at time zone 'Africa/Cairo', 'DD/MM HH24:MI') $$;

-- ───────────────────────── the rules about time ─────────────────────────
-- when a booking lapses by itself: only in a unit with auto_lapse; null = never
create function inpatient.lapses_at(b inpatient.bookings) returns timestamptz language sql stable security definer set search_path = pg_catalog, public as $$
  select case when u.auto_lapse then b.arrive_at + make_interval(mins => s.lapse_minutes) end
    from inpatient.beds d join inpatient.units u on u.id = d.unit_id join inpatient.settings s on s.branch_id = d.branch_id where d.id = b.bed_id $$;
create function inpatient.live(b inpatient.bookings) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select b.status = 'booked' and coalesce(inpatient.lapses_at(b) > now(), true) $$;
-- records what is due. Every write calls it; a scheduler may call inpatient.lapse_due(null). Nothing else depends on the scheduler.
create function inpatient.lapse_due(p_branch uuid default null) returns integer language plpgsql security definer set search_path = pg_catalog, public as $$
declare b inpatient.bookings; n integer := 0;
begin
  for b in select x.* from inpatient.bookings x where x.status = 'booked' and (p_branch is null or x.branch_id = p_branch) and not inpatient.live(x) order by x.arrive_at for update of x skip locked loop
    update inpatient.bookings set status = 'lapsed', closed_at = inpatient.lapses_at(b) where id = b.id;
    perform inpatient.log(b.branch_id, null, 'booking_lapsed', b.id::text, b.bed_id, null, jsonb_build_object('arrive_at', b.arrive_at), 'لم يصل المريض في الموعد');
    n := n + 1;
  end loop;
  return n;
end $$;

-- the latest time a stay may leave the bed so that it is clean before the next booking (null = no booking after this moment)
create function inpatient.last_out(p_bed integer, p_after timestamptz, p_skip uuid default null) returns timestamptz language sql stable security definer set search_path = pg_catalog, public as $$
  select min(b.arrive_at) - make_interval(mins => s.cleaning_minutes + case when s.ready_before = 'reserved' then s.reserve_minutes else 0 end)
    from inpatient.bookings b join inpatient.settings s on s.branch_id = b.branch_id
   where b.bed_id = p_bed and inpatient.live(b) and b.arrive_at > p_after and b.id is distinct from p_skip group by s.cleaning_minutes, s.reserve_minutes, s.ready_before $$;

-- why the bed cannot hold p_from → p_to (null = it can)
create function inpatient.conflict(p_bed integer, p_from timestamptz, p_to timestamptz, p_is_booking boolean, p_skip_booking uuid, p_skip_stay uuid) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s inpatient.settings; before_gap interval; lo timestamptz; e timestamptz;
begin
  select x.* into strict s from inpatient.settings x join inpatient.beds d on d.branch_id = x.branch_id where d.id = p_bed;
  before_gap := make_interval(mins => case when p_is_booking and s.ready_before = 'reserved' then s.reserve_minutes else 0 end);
  -- a booking that starts at or before p_from: a late one still holds the bed for its whole length
  select max(case when b.arrive_at < now() then greatest(b.until_at, now() + (b.until_at - b.arrive_at)) else b.until_at end) into e
    from inpatient.bookings b where b.bed_id = p_bed and inpatient.live(b) and b.arrive_at <= p_from and b.id is distinct from p_skip_booking;
  if e + make_interval(mins => s.cleaning_minutes) + before_gap > p_from then return 'السرير محجوز لمريض آخر في هذا الوقت'; end if;
  lo := inpatient.last_out(p_bed, p_from, p_skip_booking);
  if lo < p_to then return 'السرير لن يكون جاهزًا قبل الحجز التالي. آخر موعد للخروج ' || inpatient.hm(lo); end if;
  -- the patient lying there now: until the expected end, or now when he is over it
  select greatest(y.expected_end, now()) into e from inpatient.stay_beds g join inpatient.stays y on y.id = g.stay_id
   where g.bed_id = p_bed and g.ended_at is null and g.stay_id is distinct from p_skip_stay;
  if e + make_interval(mins => s.cleaning_minutes) + before_gap > p_from then return 'السرير مشغول، والخروج المتوقع ' || inpatient.hm(e); end if;
  select greatest(c.due_at, now()) into e from inpatient.cleanings c where c.bed_id = p_bed and c.ended_at is null;
  if e + before_gap > p_from then return 'السرير تحت التنظيف'; end if;
  return null;
end $$;

-- the database refuses, whoever writes: the bed's row is locked first, so two people cannot take the same bed at the same moment
create function inpatient.booking_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare d inpatient.beds; m text;
begin
  if (select branch_id from public.patients where id = new.patient_id) is distinct from new.branch_id then raise exception 'المريض ليس من أرشيف هذا الفرع' using errcode = '42501'; end if;
  if new.status <> 'booked' then return new; end if;
  select * into d from inpatient.beds where id = new.bed_id for update;
  if not d.active then raise exception 'السرير متوقف'; end if;
  if not (select counted from inpatient.units where id = d.unit_id) then raise exception 'غرف العمليات والإفاقة ليست للحجز من هنا'; end if;
  if new.kind = 'day_case' and new.until_at - new.arrive_at > (select make_interval(mins => day_case_minutes) from inpatient.settings where branch_id = new.branch_id)
    then raise exception 'مدة الحالة النهارية أطول من الحد الأقصى'; end if;
  m := inpatient.conflict(new.bed_id, new.arrive_at, new.until_at, true, new.id, null);
  if m is not null then raise exception '%', m using errcode = '23P01'; end if;
  return new;
end $$;
create trigger booking_guard before insert or update of bed_id, branch_id, patient_id, kind, arrive_at, until_at, status on inpatient.bookings for each row execute function inpatient.booking_guard();

create function inpatient.stay_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_bed integer; m text;
begin
  if (select branch_id from public.patients where id = new.patient_id) is distinct from new.branch_id then raise exception 'المريض ليس من أرشيف هذا الفرع' using errcode = '42501'; end if;
  if new.ended_at is not null then return new; end if;
  if new.kind = 'day_case' and new.expected_end - new.started_at > (select make_interval(mins => day_case_minutes) from inpatient.settings where branch_id = new.branch_id)
    then raise exception 'مدة الحالة النهارية أطول من الحد الأقصى'; end if;
  if tg_op = 'UPDATE' then                                                   -- a later expected end must still fit
    select bed_id into v_bed from inpatient.stay_beds where stay_id = new.id and ended_at is null;
    if v_bed is not null then
      perform 1 from inpatient.beds where id = v_bed for update;
      m := inpatient.conflict(v_bed, now(), new.expected_end, false, new.booking_id, new.id);
      if m is not null then raise exception '%', m using errcode = '23P01'; end if;
    end if;
  end if;
  return new;
end $$;
create trigger stay_guard before insert or update of branch_id, patient_id, kind, started_at, expected_end on inpatient.stays for each row execute function inpatient.stay_guard();

create function inpatient.stay_bed_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare d inpatient.beds; y inpatient.stays; m text;
begin
  if new.ended_at is not null then return new; end if;
  select * into d from inpatient.beds where id = new.bed_id for update;
  if not d.active then raise exception 'السرير متوقف'; end if;
  if not (select counted from inpatient.units where id = d.unit_id) then raise exception 'غرف العمليات والإفاقة ليست للإقامة'; end if;
  select * into y from inpatient.stays where id = new.stay_id;
  if y.ended_at is not null then raise exception 'الإقامة انتهت'; end if;
  if exists (select 1 from inpatient.cleanings where bed_id = new.bed_id and ended_at is null) then raise exception 'السرير تحت التنظيف' using errcode = '23P01'; end if;
  m := inpatient.conflict(new.bed_id, new.started_at, greatest(y.expected_end, now()), false, y.booking_id, new.stay_id);
  if m is not null then raise exception '%', m using errcode = '23P01'; end if;
  return new;
end $$;
create trigger stay_bed_guard before insert or update of bed_id, stay_id, started_at, ended_at on inpatient.stay_beds for each row execute function inpatient.stay_bed_guard();

-- no unit (so no bed, booking or stay) in a branch whose switch is off, whoever writes
create function inpatient.unit_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if not exists (select 1 from inpatient.settings where branch_id = new.branch_id and inpatient_on) then raise exception 'الفرع ليس فيه إقامة داخلية' using errcode = '42501'; end if;
  return new;
end $$;
create trigger unit_guard before insert or update of branch_id on inpatient.units for each row execute function inpatient.unit_guard();

create function inpatient.bed_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if old.active and not new.active and (exists (select 1 from inpatient.stay_beds where bed_id = old.id and ended_at is null)
      or exists (select 1 from inpatient.cleanings where bed_id = old.id and ended_at is null)
      or exists (select 1 from inpatient.bookings b where b.bed_id = old.id and inpatient.live(b))) then
    raise exception 'لا يمكن إيقاف سرير مشغول أو محجوز أو تحت التنظيف'; end if;
  return new;
end $$;
create trigger bed_guard before update of active on inpatient.beds for each row execute function inpatient.bed_guard();

-- a patient leaves his bed: the row closes and the cleaning opens
create function inpatient.free_bed(p_stay uuid, p_cause text, p_at timestamptz) returns integer language plpgsql security definer set search_path = pg_catalog, public as $$
declare g inpatient.stay_beds;
begin
  update inpatient.stay_beds set ended_at = p_at where stay_id = p_stay and ended_at is null returning * into g;
  if not found then raise exception 'الإقامة انتهت'; end if;
  insert into inpatient.cleanings(branch_id, bed_id, cause, started_at, due_at)
    select g.branch_id, g.bed_id, p_cause, p_at, p_at + make_interval(mins => cleaning_minutes) from inpatient.settings where branch_id = g.branch_id;
  return g.bed_id;
end $$;
-- INTERNAL, for the discharge step (not built): no client can call it
create function inpatient.leave_bed(p_stay uuid, p_actor uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_bed integer; v_branch uuid;
begin
  v_bed := inpatient.free_bed(p_stay, 'left', now());
  update inpatient.stays set ended_at = now() where id = p_stay returning branch_id into v_branch;
  perform inpatient.log(v_branch, p_actor, 'left', p_stay::text, v_bed, null, null);
end $$;

-- ───────────────────────── reading ─────────────────────────
create function inpatient.board(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with s as (select * from inpatient.settings where branch_id = p_branch),
  bk as (
    select b.*, p.full_name, p.patient_code, inpatient.lapses_at(b) lapses_at, inpatient.live(b) live
      from inpatient.bookings b join public.patients p on p.id = b.patient_id and p.branch_id = p_branch
     where b.branch_id = p_branch and (b.status = 'booked' or (b.status = 'lapsed' and b.closed_at > now() - interval '24 hours'))),
  st as (
    select g.bed_id, g.started_at bed_since, y.*, p.full_name, p.patient_code
      from inpatient.stay_beds g join inpatient.stays y on y.id = g.stay_id join public.patients p on p.id = y.patient_id and p.branch_id = p_branch
     where g.branch_id = p_branch and g.ended_at is null),
  bd as (
    select d.*, r.name room, st.id stay_id, c.id cleaning_id, n.id next_id, n.arrive_at next_arrive, n.arrive_at - make_interval(mins => s.reserve_minutes) next_from,
           case when st.id is not null then 'occupied' when c.id is not null then 'cleaning' when not d.active then 'stopped'
                when n.arrive_at - make_interval(mins => s.reserve_minutes) <= now() then 'reserved' else 'free' end state,
           case when st.id is not null then jsonb_build_object('id', st.id, 'patient', st.full_name, 'file_no', st.patient_code, 'kind', st.kind, 'procedure', st.procedure_name,
             'started_at', st.started_at, 'bed_since', st.bed_since, 'expected_end', st.expected_end,
             'max_end', case when st.kind = 'day_case' then st.started_at + make_interval(mins => s.day_case_minutes) end,
             'doctor', st.doctor, 'source', st.source, 'source_name', st.source_name, 'payer', st.payer, 'order_reviewed', st.order_reviewed) end stay,
           case when c.id is not null then jsonb_build_object('id', c.id, 'cause', c.cause, 'started_at', c.started_at, 'due_at', c.due_at, 'nursing_name', c.nursing_name, 'nursing_at', c.nursing_at,
             'supervision_name', c.supervision_name, 'supervision_at', c.supervision_at) end cleaning
      from inpatient.beds d cross join s left join inpatient.rooms r on r.id = d.room_id
      left join st on st.bed_id = d.id left join inpatient.cleanings c on c.bed_id = d.id and c.ended_at is null
      left join lateral (select b.id, b.arrive_at from bk b where b.bed_id = d.id and b.live order by b.arrive_at limit 1) n on true
     where d.branch_id = p_branch)
  select jsonb_build_object('now', now(), 'branch', (select jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', s.color) from clinic_finance.branch_list l where l.id = p_branch), 'setup_mode', s.setup_mode,
    'settings', jsonb_build_object('cleaning_minutes', s.cleaning_minutes, 'lapse_minutes', s.lapse_minutes, 'reserve_minutes', s.reserve_minutes, 'alert_minutes', s.alert_minutes,
       'day_case_minutes', s.day_case_minutes, 'ready_before', s.ready_before),
    'can', (select jsonb_object_agg(a, inpatient.may(a)) from unnest(array['book', 'arrive', 'cancel', 'move', 'day_case', 'beds', 'limits', 'setup', 'clean_nursing', 'clean_supervision']) a),
    'units', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'name', u.name, 'counted', u.counted, 'auto_lapse', u.auto_lapse, 'incubators', u.code = 'incubators',
        'beds', (select coalesce(jsonb_agg(jsonb_build_object('id', bd.id, 'name', bd.name, 'room', bd.room, 'kind', bd.kind, 'active', bd.active, 'stop_reason', bd.stop_reason, 'stop_note', bd.stop_note,
            'state', case when u.counted then bd.state when bd.active then 'later' else 'stopped' end, 'stay', bd.stay, 'cleaning', bd.cleaning,
            'next', case when bd.next_id is not null then jsonb_build_object('id', bd.next_id, 'arrive_at', bd.next_arrive, 'reserved_from', bd.next_from) end,
            'last_out', inpatient.last_out(bd.id, now())) order by bd.sort, bd.id), '[]') from bd where bd.unit_id = u.id)) order by u.sort, u.id), '[]') from inpatient.units u where u.branch_id = p_branch),
    'bookings', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'bed_id', b.bed_id, 'patient', b.full_name, 'file_no', b.patient_code, 'kind', b.kind, 'procedure', b.procedure_name,
        'arrive_at', b.arrive_at, 'until_at', b.until_at, 'lapses_at', b.lapses_at, 'doctor', b.doctor, 'source', b.source, 'source_name', b.source_name, 'payer', b.payer,
        'state', case when b.lapses_at - make_interval(mins => s.alert_minutes) <= now() then 'soon' when b.arrive_at < now() then 'late' else 'waiting' end) order by b.arrive_at, b.id), '[]') from bk b where b.live),
    'lapsed', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'bed_id', b.bed_id, 'patient', b.full_name, 'file_no', b.patient_code, 'arrive_at', b.arrive_at,
        'lapsed_at', coalesce(b.closed_at, b.lapses_at)) order by coalesce(b.closed_at, b.lapses_at) desc), '[]') from bk b where not b.live and coalesce(b.closed_at, b.lapses_at) > now() - interval '24 hours'),
    'doctors', (select coalesce(jsonb_agg(x.n order by x.n), '[]') from (select full_name n from clinic_people.people where branch_id = p_branch and kind in ('doctor', 'both') and status = 'active'
        union select doctor from inpatient.bookings where branch_id = p_branch union select doctor from inpatient.stays where branch_id = p_branch) x))
  from s $$;

-- the caller's branches that have inpatient: the screen asks this instead of knowing any branch. Someone without the right gets an empty list.
create function public.inpatient_branches() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not inpatient.may('view') then return '[]'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name_ar) order by l.sort, l.name_ar), '[]') from inpatient.settings s join clinic_finance.branch_list l on l.id = s.branch_id
    where s.inpatient_on and public.can_see_branch(s.branch_id));
end $$;

create function public.inpatient_board(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform inpatient.access(p_branch, 'view'); return inpatient.board(p_branch); end $$;

-- the branch's own archive only: name and file number, never a phone
create function public.inpatient_patients(p_branch uuid, p_q text) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare q text := replace(replace(replace(btrim(coalesce(p_q, '')), '\', '\\'), '%', '\%'), '_', '\_');
begin
  perform inpatient.access(p_branch, 'book');
  if length(q) < 2 then return '[]'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.full_name, 'file_no', x.patient_code, 'inside', x.inside) order by x.full_name), '[]') from (
    select p.id, p.full_name, p.patient_code, exists (select 1 from inpatient.stays y where y.patient_id = p.id and y.ended_at is null) inside
      from public.patients p where p.branch_id = p_branch and p.status = 'active' and (p.full_name ilike '%' || q || '%' or p.patient_code ilike '%' || q || '%') order by p.full_name limit 20) x);
end $$;

create function public.inpatient_log(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform inpatient.access(p_branch, 'beds');
  return (select coalesce(jsonb_agg(jsonb_build_object('at', x.at, 'by', x.by_name, 'action', x.action, 'bed', x.bed, 'unit', x.unit, 'before', x.before, 'after', x.after, 'reason', x.reason) order by x.id desc), '[]') from (
    select a.*, d.name bed, u.name unit, m.name by_name from inpatient.audit a left join inpatient.beds d on d.id = a.bed_id left join inpatient.units u on u.id = d.unit_id
      left join public.admins m on m.id = a.actor_id where a.branch_id = p_branch order by a.id desc limit 60) x);
end $$;

-- ───────────────────────── writing ─────────────────────────
create function inpatient.at(p text) returns timestamptz language plpgsql stable set search_path = pg_catalog as $$   -- the screen sends Cairo wall time
begin
  if coalesce(p, '') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$' then raise exception 'اكتب التاريخ والوقت'; end if;
  return p::timestamp at time zone 'Africa/Cairo';
end $$;

create function public.inpatient_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; s inpatient.settings; b inpatient.bookings; y inpatient.stays; d inpatient.beds; u inpatient.units; c inpatient.cleanings; g inpatient.stay_beds;
  v_from timestamptz; v_to timestamptz; v_id uuid; v_room integer; v_old integer; was jsonb; v_kind text; t text; x text;
begin
  me := inpatient.access(p_branch, case p_action when 'book' then 'book' when 'cancel' then 'cancel' when 'arrive' then 'arrive' when 'move' then 'move' when 'day_case' then 'day_case'
    when 'clean' then 'view' when 'bed_add' then 'beds' when 'bed_edit' then 'beds' when 'unit_add' then 'beds' when 'limits' then 'limits' else '-' end);
  perform inpatient.lapse_due(p_branch);
  select * into strict s from inpatient.settings where branch_id = p_branch;

  if p_action in ('book', 'day_case') then
    v_kind := case p_action when 'book' then 'stay' else 'day_case' end;
    if not exists (select 1 from public.patients where id = (p->>'patient_id')::uuid and branch_id = p_branch and status = 'active') then raise exception 'اختر المريض من أرشيف المستشفى'; end if;
    if length(btrim(coalesce(p->>'doctor', ''))) < 2 then raise exception 'اكتب الطبيب المعالج'; end if;
    if coalesce(p->>'source', '') not in ('doctor', 'entity', 'sales', 'direct') then raise exception 'اختر مصدر الحالة'; end if;
    if p->>'source' <> 'direct' and length(btrim(coalesce(p->>'source_name', ''))) < 2 then raise exception 'اكتب اسم مصدر الحالة'; end if;
    if coalesce(p->>'payer', '') not in ('cash', 'insurance', 'entity') then raise exception 'اختر نوع الدفع'; end if;
    if not exists (select 1 from inpatient.beds where id = (p->>'bed_id')::int and branch_id = p_branch) then raise exception 'السرير غير موجود'; end if;
    v_from := inpatient.at(p->>'arrive');
    if v_from < now() - interval '10 minutes' then raise exception 'موعد الوصول فات'; end if;
    if v_from > now() + interval '180 days' then raise exception 'موعد الوصول بعيد جدًا'; end if;
    v_from := greatest(v_from, now());
    if v_kind = 'stay' then
      if coalesce(p->>'nights', '') !~ '^\d{1,2}$' or (p->>'nights')::int < 1 then raise exception 'اكتب عدد الليالي من 1 إلى 99'; end if;
      v_to := v_from + make_interval(days => (p->>'nights')::int);
    else
      if length(btrim(coalesce(p->>'procedure', ''))) < 2 then raise exception 'اكتب الإجراء'; end if;
      v_to := inpatient.at(p->>'leave');
      if v_to <= v_from then raise exception 'الخروج المتوقع لازم يكون بعد الدخول'; end if;
      if v_to - v_from > make_interval(mins => s.day_case_minutes) then raise exception 'أقصى مدة للحالة النهارية % ساعات', round(s.day_case_minutes / 60.0, 1)::float; end if;
    end if;
    if exists (select 1 from inpatient.stays where patient_id = (p->>'patient_id')::uuid and ended_at is null) then raise exception 'المريض موجود على سرير الآن'; end if;
    insert into inpatient.bookings(branch_id, bed_id, patient_id, kind, procedure_name, arrive_at, until_at, doctor, source, source_name, payer, is_test, created_by)
      values (p_branch, (p->>'bed_id')::int, (p->>'patient_id')::uuid, v_kind, btrim(coalesce(p->>'procedure', '')), v_from, v_to, btrim(p->>'doctor'), p->>'source',
              case when p->>'source' = 'direct' then '' else btrim(p->>'source_name') end, p->>'payer', s.setup_mode, me) returning * into b;
    perform inpatient.log(p_branch, me, 'booked', b.id::text, b.bed_id, null, jsonb_build_object('kind', b.kind, 'arrive_at', b.arrive_at, 'until_at', b.until_at));
    if v_kind = 'stay' or v_from > now() then return inpatient.board(p_branch); end if;
    p := p || jsonb_build_object('id', b.id); p_action := 'arrive';            -- a day case that starts now goes straight onto the bed
  end if;

  if p_action = 'arrive' then
    select * into b from inpatient.bookings where id = (p->>'id')::uuid and branch_id = p_branch for update;
    if not found then raise exception 'الحجز غير موجود'; end if;
    if b.status <> 'booked' then raise exception '%', case b.status when 'lapsed' then 'الحجز انتهى تلقائيًا. احجز من جديد' when 'arrived' then 'تم تأكيد الوصول من قبل' else 'الحجز ملغي' end; end if;
    if jsonb_typeof(p->'order_reviewed') is distinct from 'boolean' then raise exception 'اختر حالة أمر الدخول'; end if;
    if exists (select 1 from inpatient.stays where patient_id = b.patient_id and ended_at is null) then raise exception 'المريض موجود على سرير الآن'; end if;
    v_to := case when b.until_at > now() then b.until_at else now() + (b.until_at - b.arrive_at) end;
    if b.kind = 'day_case' then v_to := least(v_to, now() + make_interval(mins => s.day_case_minutes)); end if;
    update inpatient.bookings set status = 'arrived', closed_by = me, closed_at = now() where id = b.id;
    insert into inpatient.stays(branch_id, booking_id, patient_id, kind, procedure_name, started_at, expected_end, doctor, source, source_name, payer, order_reviewed, is_test, created_by)
      values (p_branch, b.id, b.patient_id, b.kind, b.procedure_name, now(), v_to, coalesce(nullif(btrim(p->>'doctor'), ''), b.doctor), b.source, b.source_name, b.payer, (p->>'order_reviewed')::boolean, b.is_test, me) returning * into y;
    insert into inpatient.stay_beds(branch_id, stay_id, bed_id, started_at, created_by) values (p_branch, y.id, b.bed_id, now(), me);
    perform inpatient.log(p_branch, me, 'arrived', y.id::text, b.bed_id, null, jsonb_build_object('booking', b.id, 'expected_end', y.expected_end, 'order_reviewed', y.order_reviewed, 'doctor', y.doctor));

  elsif p_action = 'cancel' then
    if coalesce(p->>'reason', '') not in ('patient', 'postponed', 'other_bed', 'other') then raise exception 'اختر سبب الإلغاء'; end if;
    if p->>'reason' = 'other' and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الإلغاء'; end if;
    if jsonb_typeof(p->'accounts_agreed') is distinct from 'boolean' then raise exception 'اختر: تم الاتفاق مع حسابات المرضى أم لا'; end if;
    select * into b from inpatient.bookings where id = (p->>'id')::uuid and branch_id = p_branch for update;
    if not found then raise exception 'الحجز غير موجود'; end if;
    if b.status <> 'booked' then raise exception 'الحجز لم يعد قائمًا'; end if;
    update inpatient.bookings set status = 'cancelled', closed_by = me, closed_at = now(), cancel_reason = p->>'reason', cancel_note = btrim(coalesce(p->>'note', '')), accounts_agreed = (p->>'accounts_agreed')::boolean where id = b.id;
    perform inpatient.log(p_branch, me, 'booking_cancelled', b.id::text, b.bed_id, null, jsonb_build_object('reason', p->>'reason', 'accounts_agreed', (p->>'accounts_agreed')::boolean), btrim(coalesce(p->>'note', '')));

  elsif p_action = 'move' then
    if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب النقل'; end if;
    select * into y from inpatient.stays where id = (p->>'stay_id')::uuid and branch_id = p_branch and ended_at is null for update;
    if not found then raise exception 'الإقامة غير موجودة أو انتهت'; end if;
    select * into g from inpatient.stay_beds where stay_id = y.id and ended_at is null;
    if g.bed_id = (p->>'bed_id')::int then raise exception 'اختر سريرًا آخر'; end if;
    if not exists (select 1 from inpatient.beds where id = (p->>'bed_id')::int and branch_id = p_branch) then raise exception 'السرير غير موجود'; end if;
    perform 1 from inpatient.beds where id in (g.bed_id, (p->>'bed_id')::int) order by id for update;     -- both beds, always in the same order
    if exists (select 1 from inpatient.bookings z where z.bed_id = (p->>'bed_id')::int and inpatient.live(z) and z.arrive_at - make_interval(mins => s.reserve_minutes) <= now())
      then raise exception 'السرير محجوز لمريض آخر'; end if;
    v_old := inpatient.free_bed(y.id, 'moved', now());
    insert into inpatient.stay_beds(branch_id, stay_id, bed_id, started_at, move_reason, created_by) values (p_branch, y.id, (p->>'bed_id')::int, now(), btrim(p->>'reason'), me);
    perform inpatient.log(p_branch, me, 'moved', y.id::text, (p->>'bed_id')::int, jsonb_build_object('bed_id', v_old), jsonb_build_object('bed_id', (p->>'bed_id')::int, 'at', now()), btrim(p->>'reason'));

  elsif p_action = 'clean' then
    select * into c from inpatient.cleanings where id = (p->>'id')::uuid and branch_id = p_branch for update;
    if not found or c.ended_at is not null then raise exception 'التنظيف انتهى من قبل'; end if;
    t := nullif(btrim(coalesce(p->>'nursing', '')), ''); x := nullif(btrim(coalesce(p->>'supervision', '')), '');
    if c.nursing_at is not null then t := null; end if;
    if c.supervision_at is not null then x := null; end if;
    if t is null and x is null then raise exception 'اكتب اسم من أكّد'; end if;
    if t is not null then
      perform inpatient.access(p_branch, 'clean_nursing');
      update inpatient.cleanings set nursing_name = left(t, 120), nursing_by = me, nursing_at = now() where id = c.id returning * into c;
      perform inpatient.log(p_branch, me, 'clean_nursing', c.id::text, c.bed_id, null, jsonb_build_object('name', c.nursing_name));
    end if;
    if x is not null then
      perform inpatient.access(p_branch, 'clean_supervision');
      update inpatient.cleanings set supervision_name = left(x, 120), supervision_by = me, supervision_at = now() where id = c.id returning * into c;
      perform inpatient.log(p_branch, me, 'clean_supervision', c.id::text, c.bed_id, null, jsonb_build_object('name', c.supervision_name));
    end if;
    if c.nursing_name = c.supervision_name then raise exception 'التأكيدان لشخصين مختلفين'; end if;
    -- outside «وضع التجهيز» the two confirmations come from two accounts
    if not s.setup_mode and c.nursing_by = c.supervision_by then raise exception 'التأكيد الثاني من حساب شخص آخر' using errcode = '42501'; end if;
    if c.nursing_at is not null and c.supervision_at is not null then
      update inpatient.cleanings set ended_at = now() where id = c.id;
      perform inpatient.log(p_branch, me, 'bed_ready', c.id::text, c.bed_id, null, null);
    end if;

  elsif p_action in ('bed_add', 'bed_edit') then
    t := btrim(coalesce(p->>'name', ''));
    if length(t) not between 1 and 60 then raise exception 'اكتب اسم السرير'; end if;
    if p_action = 'bed_add' then
      select * into u from inpatient.units where id = (p->>'unit_id')::int and branch_id = p_branch;
      if not found then raise exception 'اختر الوحدة'; end if;
      v_kind := coalesce(nullif(p->>'kind', ''), 'normal');
    else
      select * into d from inpatient.beds where id = (p->>'bed_id')::int and branch_id = p_branch for update;
      if not found then raise exception 'السرير غير موجود'; end if;
      select * into u from inpatient.units where id = d.unit_id;
      v_kind := coalesce(nullif(p->>'kind', ''), d.kind);
    end if;
    if (case when not u.counted then v_kind not in ('operating_room', 'recovery') when u.code = 'incubators' then v_kind not in ('normal', 'capsule') else v_kind <> 'normal' end) then raise exception 'اختر نوع السرير'; end if;
    if exists (select 1 from inpatient.beds z where z.unit_id = u.id and z.name = t and z.id is distinct from d.id) then raise exception 'يوجد سرير بنفس الاسم في هذه الوحدة'; end if;
    x := nullif(btrim(coalesce(p->>'room', '')), '');
    if x is not null then
      insert into inpatient.rooms(branch_id, unit_id, name) values (p_branch, u.id, left(x, 60)) on conflict (unit_id, name) do nothing;
      select id into v_room from inpatient.rooms where unit_id = u.id and name = left(x, 60);
    end if;
    if p_action = 'bed_add' then
      insert into inpatient.beds(branch_id, unit_id, room_id, name, kind, sort) values (p_branch, u.id, v_room, t, v_kind, (select coalesce(max(sort), 0) + 1 from inpatient.beds where unit_id = u.id)) returning * into d;
      perform inpatient.log(p_branch, me, 'bed_added', d.id::text, d.id, null, jsonb_build_object('name', d.name, 'kind', d.kind, 'room', x));
    else
      if jsonb_typeof(p->'active') is distinct from 'boolean' then raise exception 'اختر حالة السرير'; end if;
      if not (p->>'active')::boolean and coalesce(p->>'stop_reason', '') not in ('maintenance', 'infection', 'other') then raise exception 'اختر سبب الإيقاف'; end if;
      if not (p->>'active')::boolean and p->>'stop_reason' = 'other' and length(btrim(coalesce(p->>'stop_note', ''))) < 3 then raise exception 'اكتب سبب الإيقاف'; end if;
      was := jsonb_build_object('name', d.name, 'kind', d.kind, 'active', d.active, 'stop_reason', d.stop_reason, 'room', (select name from inpatient.rooms where id = d.room_id));
      update inpatient.beds set name = t, kind = v_kind, room_id = v_room, active = (p->>'active')::boolean, stop_reason = case when not (p->>'active')::boolean then p->>'stop_reason' end,
        stop_note = case when (p->>'active')::boolean then '' else left(btrim(coalesce(p->>'stop_note', '')), 300) end where id = d.id returning * into d;
      perform inpatient.log(p_branch, me, 'bed_edited', d.id::text, d.id, was, jsonb_build_object('name', d.name, 'kind', d.kind, 'active', d.active, 'stop_reason', d.stop_reason, 'room', x), d.stop_note);
    end if;

  elsif p_action = 'unit_add' then
    t := btrim(coalesce(p->>'name', ''));
    if length(t) not between 2 and 60 then raise exception 'اكتب اسم الوحدة'; end if;
    if exists (select 1 from inpatient.units where branch_id = p_branch and name = t) then raise exception 'توجد وحدة بنفس الاسم'; end if;
    insert into inpatient.units(branch_id, code, name, sort) values (p_branch, 'unit-' || replace(gen_random_uuid()::text, '-', ''), t,
      (select coalesce(max(sort), 0) + 1 from inpatient.units where branch_id = p_branch and counted)) returning * into u;
    perform inpatient.log(p_branch, me, 'unit_added', u.id::text, null, null, jsonb_build_object('name', u.name));

  elsif p_action = 'limits' then
    foreach t in array array['cleaning_minutes', 'lapse_minutes', 'reserve_minutes', 'alert_minutes', 'day_case_minutes'] loop
      if coalesce(p->>t, '') !~ '^\d{1,4}$' then raise exception 'اكتب المدد بالأرقام'; end if;
    end loop;
    if (p->>'alert_minutes')::int >= (p->>'lapse_minutes')::int then raise exception 'التنبيه لازم يكون قبل الإلغاء'; end if;
    if coalesce(p->>'ready_before', '') not in ('reserved', 'arrival') then raise exception 'اختر متى يكون السرير جاهزًا'; end if;
    was := to_jsonb(s) - 'updated_by' - 'updated_at' - 'branch_id' - 'setup_mode';
    begin
      update inpatient.settings set cleaning_minutes = (p->>'cleaning_minutes')::int, lapse_minutes = (p->>'lapse_minutes')::int, reserve_minutes = (p->>'reserve_minutes')::int,
        alert_minutes = (p->>'alert_minutes')::int, day_case_minutes = (p->>'day_case_minutes')::int, ready_before = p->>'ready_before', updated_by = me, updated_at = now()
        where branch_id = p_branch returning * into s;                         -- setup_mode is not here on purpose
    exception when check_violation then raise exception 'المدة خارج الحد المسموح'; end;
    perform inpatient.log(p_branch, me, 'limits', p_branch::text, null, was, to_jsonb(s) - 'updated_by' - 'updated_at' - 'branch_id' - 'setup_mode');
  else raise exception 'إجراء غير معروف';
  end if;
  return inpatient.board(p_branch);
end $$;

-- the first units and beds of a hospital, neutral names, everything editable afterwards: 12 + 10 + 6 + 8 + 4 = 40 counted, and 2 operating rooms + 2 recovery beds apart
create function inpatient.setup_branch(p_branch uuid, p_actor uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform 1 from inpatient.settings where branch_id = p_branch and inpatient_on for update;
  if not found then raise exception 'الفرع ليس فيه إقامة داخلية' using errcode = '42501'; end if;
  if exists (select 1 from inpatient.units where branch_id = p_branch) then raise exception 'الفرع له وحدات وأسرّة بالفعل'; end if;
  insert into inpatient.units(branch_id, code, name, counted, auto_lapse, sort) values
    (p_branch, 'ward', 'الإقامة الداخلية', true, true, 1), (p_branch, 'intermediate', 'الرعاية المتوسطة', true, false, 2), (p_branch, 'intensive', 'الرعاية المركزة', true, false, 3),
    (p_branch, 'incubators', 'الحضانات', true, false, 4), (p_branch, 'emergency', 'الطوارئ', true, false, 5), (p_branch, 'theatre', 'العمليات', false, false, 90);
  insert into inpatient.beds(branch_id, unit_id, name, kind, sort)
    select p_branch, u.id, case when u.code = 'incubators' then 'حضانة ' else 'سرير ' end || n, case when u.code = 'incubators' and n <= 2 then 'capsule' else 'normal' end, n
      from (values ('ward', 12), ('intermediate', 10), ('intensive', 6), ('incubators', 8), ('emergency', 4)) q(code, total)
      join inpatient.units u on u.branch_id = p_branch and u.code = q.code cross join lateral generate_series(1, q.total) n order by u.sort, n;
  insert into inpatient.beds(branch_id, unit_id, name, kind, sort)
    select p_branch, u.id, q.name, q.kind, q.sort from (values ('غرفة 1', 'operating_room', 1), ('غرفة 2', 'operating_room', 2), ('إفاقة 1', 'recovery', 3), ('إفاقة 2', 'recovery', 4)) q(name, kind, sort)
      join inpatient.units u on u.branch_id = p_branch and u.code = 'theatre' order by q.sort;
  perform inpatient.log(p_branch, p_actor, 'branch_setup', p_branch::text, null, null, null);
end $$;
create function public.inpatient_setup(p_branch uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := inpatient.access(p_branch, 'setup');                         -- the super admin only
begin perform inpatient.setup_branch(p_branch, me); return inpatient.board(p_branch); end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on function inpatient.may(text), inpatient.access(uuid, text), inpatient.log(uuid, uuid, text, text, integer, jsonb, jsonb, text), inpatient.hm(timestamptz), inpatient.lapses_at(inpatient.bookings),
  inpatient.live(inpatient.bookings), inpatient.lapse_due(uuid), inpatient.last_out(integer, timestamptz, uuid), inpatient.conflict(integer, timestamptz, timestamptz, boolean, uuid, uuid), inpatient.booking_guard(),
  inpatient.stay_guard(), inpatient.stay_bed_guard(), inpatient.bed_guard(), inpatient.free_bed(uuid, text, timestamptz), inpatient.leave_bed(uuid, uuid), inpatient.board(uuid), inpatient.at(text), inpatient.unit_guard(), inpatient.setup_branch(uuid, uuid) from public, anon, authenticated;
-- grant-decision: inpatient.may
-- grant-decision: inpatient.access
-- grant-decision: inpatient.log
-- grant-decision: inpatient.lapses_at
-- grant-decision: inpatient.live
-- grant-decision: inpatient.lapse_due
-- grant-decision: inpatient.last_out
-- grant-decision: inpatient.conflict
-- grant-decision: inpatient.booking_guard
-- grant-decision: inpatient.stay_guard
-- grant-decision: inpatient.stay_bed_guard
-- grant-decision: inpatient.bed_guard
-- grant-decision: inpatient.free_bed
-- grant-decision: inpatient.leave_bed
-- grant-decision: inpatient.board
-- grant-decision: inpatient.unit_guard
-- grant-decision: inpatient.setup_branch
revoke all on function public.inpatient_branches(), public.inpatient_setup(uuid), public.inpatient_board(uuid), public.inpatient_patients(uuid, text), public.inpatient_log(uuid), public.inpatient_act(uuid, text, jsonb) from public, anon;
grant execute on function public.inpatient_branches(), public.inpatient_setup(uuid), public.inpatient_board(uuid), public.inpatient_patients(uuid, text), public.inpatient_log(uuid), public.inpatient_act(uuid, text, jsonb) to authenticated;
-- grant-decision: public.inpatient_branches
-- grant-decision: public.inpatient_setup
-- grant-decision: public.inpatient_board
-- grant-decision: public.inpatient_patients
-- grant-decision: public.inpatient_log
-- grant-decision: public.inpatient_act

-- ───────────────────────── the first hospital: its row, then the same setup any later one gets ─────────────────────────
insert into inpatient.settings(branch_id, inpatient_on, color) values ('b0000000-0000-4000-8000-000000000002', true, '#026A71');
select inpatient.setup_branch('b0000000-0000-4000-8000-000000000002', null);
do $$ begin
  if (select count(*) from inpatient.beds d join inpatient.units u on u.id = d.unit_id where u.counted) <> 40 or (select count(*) from inpatient.beds) <> 44 then raise exception 'عدد الأسرّة غير صحيح'; end if;
end $$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
insert into dry(step, ok, actual) select 'nothing outside the new schema changed (functions, rights, columns, triggers, rules, the Swnw rooms)', (select h from was) = (select md5(string_agg(x, '|' order by x)) from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'inpatient') and n.nspname !~ '^pg_' and p.proname not like 'inpatient\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'inpatient') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'inpatient'
    union all select 'p' || p.polrelid::regclass::text || p.polname || coalesce(pg_get_expr(p.polqual, p.polrelid), '') || coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') from pg_policy p
    union all select 'r' || md5(coalesce(string_agg(r::text, '' order by r.id), '')) from clinic_reception.rooms r) q), null;
insert into dry(step, ok, actual) select '40 beds counted, 4 apart', count(*) filter (where u.counted) = 40 and count(*) filter (where not u.counted) = 4, count(*)::text from inpatient.beds d join inpatient.units u on u.id = d.unit_id;
insert into dry(step, ok, actual) select 'every new table: branch_id, row security, the wall, no client right', bool_and(c.relrowsecurity and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'branch_id' and a.attnotnull)
    and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall') and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') and not has_table_privilege('anon', c.oid, 'select,insert,update,delete')), count(*)::text
  from pg_class c where c.relnamespace = 'inpatient'::regnamespace and c.relkind = 'r';
insert into dry(step, ok, actual) select 'inside functions closed to clients, the six doors closed to visitors', bool_and(case when n.nspname = 'inpatient' then not has_function_privilege('authenticated', p.oid, 'execute') else has_function_privilege('authenticated', p.oid, 'execute') end
    and not has_function_privilege('anon', p.oid, 'execute')), count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'inpatient' or p.proname like 'inpatient\_%';
do $$
declare zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; sw constant uuid := '00000000-0000-4000-8000-000000000002';
  us uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid()]; ad uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid()];
  roles text[] := array['general_manager', 'general_manager', 'reception', 'reception']; pz uuid; ps uuid; v_bed integer; v_other integer; r jsonb; m text; v_book uuid; v_stay uuid; i integer; f text; tomorrow text;
begin
  -- 1 manager with Zamzam · 2 manager without it · 3 reception (Swnw) · 4 reception (Zamzam)
  for i in 1..4 loop
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (us[i], 'authenticated', 'authenticated', 'bb-' || i || left(us[i]::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(id, user_id, name, email, role, active) values (ad[i], us[i], 'حساب تجربة ' || i, 'bb-' || i || left(us[i]::text, 8) || '@invalid.test', roles[i], true);
  end loop;
  insert into public.admin_branches(admin_id, branch_id) values (ad[1], zm), (ad[4], zm) on conflict do nothing;
  insert into public.patients(full_name, phone, age, branch_id, created_by) values ('مريض تجربة أسرة زمزم', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, zm, ad[1]) returning id into pz;
  insert into public.patients(full_name, phone, age, branch_id, created_by) values ('مريض تجربة أسرة سونو', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, sw, ad[1]) returning id into ps;
  select d.id into v_bed from inpatient.beds d join inpatient.units u on u.id = d.unit_id where u.code = 'ward' order by d.sort limit 1;
  select d.id into v_other from inpatient.beds d join inpatient.units u on u.id = d.unit_id where u.code = 'intermediate' order by d.sort limit 1;
  tomorrow := to_char((now() at time zone 'Africa/Cairo') + interval '1 day', 'YYYY-MM-DD"T"HH24:MI');

  for i in 0..4 loop
    if i = 1 then continue; end if;
    perform set_config('request.jwt.claim.sub', case when i = 0 then '' else us[i]::text end, true); perform set_config('request.jwt.claims', case when i = 0 then '' else jsonb_build_object('sub', us[i], 'role', 'authenticated')::text end, true);
    perform set_config('ssmpd.ro', '', true);
    m := '';
    foreach f in array array['board', 'patients', 'act'] loop
      begin
        case f when 'board' then r := public.inpatient_board(zm); when 'patients' then r := public.inpatient_patients(zm, 'مريض'); else r := public.inpatient_act(zm, 'book', '{}'); end case;
        m := m || f || ' accepted ';
      exception when insufficient_privilege then null; when others then m := m || f || ' ' || sqlstate || ' '; end;
    end loop;
    insert into dry(step, ok, actual) values ('refused, no data: ' || (array['no account', '', 'general manager without Zamzam', 'Swnw reception', 'Zamzam reception (its role is not added yet)'])[i + 1], m = '', m);
  end loop;

  perform set_config('request.jwt.claim.sub', us[1]::text, true); perform set_config('request.jwt.claims', jsonb_build_object('sub', us[1], 'role', 'authenticated')::text, true);
  perform set_config('ssmpd.ro', '', true);
  begin perform public.inpatient_board(sw); m := 'accepted'; exception when others then m := sqlstate; end;
  insert into dry(step, ok, actual) values ('the module does not exist for the Swnw branch', m = '42501', m);
  r := public.inpatient_board(zm); insert into dry(step, ok, actual) values ('the manager with Zamzam sees the board in setup mode', (r->>'setup_mode')::boolean and jsonb_array_length(r->'units') = 6, r->>'setup_mode');
  r := public.inpatient_patients(zm, 'مريض تجربة أسرة'); insert into dry(step, ok, actual) values ('the search finds this branch only, without a phone', jsonb_array_length(r) = 1 and r->0->>'id' = pz::text and not r->0 ? 'phone', jsonb_array_length(r)::text);
  begin perform public.inpatient_act(zm, 'book', jsonb_build_object('bed_id', v_bed, 'patient_id', ps, 'arrive', tomorrow, 'nights', 1, 'doctor', 'د. تجربة', 'source', 'direct', 'payer', 'cash')); m := 'accepted'; exception when others then m := sqlerrm; end;
  insert into dry(step, ok, actual) values ('a Swnw patient cannot be booked', m <> 'accepted', m);
  r := public.inpatient_act(zm, 'book', jsonb_build_object('bed_id', v_bed, 'patient_id', pz, 'arrive', tomorrow, 'nights', 1, 'doctor', 'د. تجربة', 'source', 'direct', 'payer', 'cash'));
  v_book := (r->'bookings'->0->>'id')::uuid; insert into dry(step, ok, actual) values ('a booking is kept as a test one', jsonb_array_length(r->'bookings') = 1 and (select is_test from inpatient.bookings where id = v_book), null);
  begin perform public.inpatient_act(zm, 'book', jsonb_build_object('bed_id', v_bed, 'patient_id', pz, 'arrive', tomorrow, 'nights', 1, 'doctor', 'د. تجربة', 'source', 'direct', 'payer', 'cash')); m := 'accepted'; exception when others then m := sqlstate; end;
  insert into dry(step, ok, actual) values ('a second booking on the same bed is refused', m = '23P01', m);
  r := public.inpatient_act(zm, 'arrive', jsonb_build_object('id', v_book, 'order_reviewed', true)); select id into v_stay from inpatient.stays where booking_id = v_book;
  r := public.inpatient_act(zm, 'move', jsonb_build_object('stay_id', v_stay, 'bed_id', v_other, 'reason', 'تجربة'));
  insert into dry(step, ok, actual) values ('a move sends the old bed to cleaning', exists (select 1 from inpatient.cleanings where bed_id = v_bed and ended_at is null) and exists (select 1 from inpatient.stay_beds where bed_id = v_other and ended_at is null), null);
  insert into dry(step, ok, actual) values ('the scheduler function runs', inpatient.lapse_due() = 0, null);
  perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claims', '', true); perform set_config('ssmpd.ro', '', true);
end $$;
do $$   -- a temporary second hospital and the Swnw branch: the switch decides
declare zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; h2 uuid := gen_random_uuid(); us uuid := gen_random_uuid(); ad uuid := gen_random_uuid(); r jsonb; m text;
begin
  insert into public.inventory_branches(id, name) values (h2, 'مستشفى تجربة مؤقت');
  insert into public.branch_settings(branch_id, doc_prefix, is_default, sort) values (h2, 'ZZTH', false, 99);
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (us, 'authenticated', 'authenticated', 'bh-' || left(us::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(id, user_id, name, email, role, active) values (ad, us, 'حساب تجربة مستشفى', 'bh-' || left(us::text, 8) || '@invalid.test', 'general_manager', true);
  insert into public.admin_branches(admin_id, branch_id) values (ad, h2) on conflict do nothing;
  begin perform inpatient.setup_branch(h2, null); m := 'accepted'; exception when others then m := sqlstate; end;
  insert into dry(step, ok, actual) values ('a branch without the switch cannot be set up', m = '42501', m);
  insert into inpatient.settings(branch_id, inpatient_on) values (h2, true); perform inpatient.setup_branch(h2, null);
  insert into dry(step, ok, actual) select 'the second hospital has its own 40 beds, Zamzam keeps its own', count(*) filter (where d.branch_id = h2) = 40 and count(*) filter (where d.branch_id = zm) = 40, count(*)::text from inpatient.beds d join inpatient.units u on u.id = d.unit_id where u.counted;
  perform set_config('request.jwt.claim.sub', us::text, true); perform set_config('request.jwt.claims', jsonb_build_object('sub', us, 'role', 'authenticated')::text, true); perform set_config('ssmpd.ro', '', true);
  r := public.inpatient_branches(); insert into dry(step, ok, actual) values ('its manager sees his hospital only', jsonb_array_length(r) = 1 and r->0->>'id' = h2::text and jsonb_array_length(public.inpatient_board(h2)->'units') = 6, jsonb_array_length(r)::text);
  begin perform public.inpatient_board(zm); m := 'accepted'; exception when others then m := sqlstate; end;
  insert into dry(step, ok, actual) values ('and is refused at Zamzam', m = '42501', m);
  perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claims', '', true); perform set_config('ssmpd.ro', '', true);
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from inpatient.bookings where not is_test) or exists (select 1 from inpatient.stays where not is_test) then
    raise exception 'فيه حجوزات أو إقامات حقيقية: احفظها الأول'; end if;
end $$;
drop function public.inpatient_branches(), public.inpatient_setup(uuid), public.inpatient_board(uuid), public.inpatient_patients(uuid, text), public.inpatient_log(uuid), public.inpatient_act(uuid, text, jsonb);
drop schema inpatient cascade;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry(step, ok, actual) select 'after the rollback everything is as before', (select h from was) = (select md5(string_agg(x, '|' order by x)) from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'inpatient') and n.nspname !~ '^pg_' and p.proname not like 'inpatient\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'inpatient') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'inpatient'
    union all select 'p' || p.polrelid::regclass::text || p.polname || coalesce(pg_get_expr(p.polqual, p.polrelid), '') || coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') from pg_policy p
    union all select 'r' || md5(coalesce(string_agg(r::text, '' order by r.id), '')) from clinic_reception.rooms r) q) and to_regnamespace('inpatient') is null and to_regprocedure('public.inpatient_board(uuid)') is null, null;
select case when ok then 'PASS' else 'FAIL' end result, step, actual from dry order by ok nulls first, n;
rollback;
