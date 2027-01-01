-- The case file and its open account of a hospital
-- A dry run of 20261231100000_case_file_base.sql and 20261231110000_case_file_account.sql on the live server. Invented accounts (@invalid.test) and an invented patient only.
-- ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified. Run as postgres. Output: ONE table, failures first.
begin;
savepoint case_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'case_file') and n.nspname !~ '^pg_' and p.proname not like 'case\_file%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'case_file') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'case_file'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regnamespace('case_file') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('hospital.assignments') is null or to_regclass('inpatient.stay_beds') is null then raise exception 'طبّق 20261229100000 و20261230100000 الأول'; end if;
end $$;

create schema case_file;
revoke all on schema case_file from public, anon, authenticated;

insert into hospital.duties(code, name, services, sort) values ('patient_accounts', 'حسابات المرضى', '{case_file}', 9601), ('hospital_cash', 'خزنة المستشفى', '{case_file}', 9602);

-- ───────────────────────── tables ─────────────────────────
create table case_file.branches (
  branch_id uuid primary key references inpatient.settings(branch_id),
  case_on boolean not null default false,                                      -- THE switch
  on_since timestamptz,                                                        -- kept by a trigger: a stay that ended before it gets no account
  setup_mode boolean not null default true,                                    -- «وضع التجهيز»: every account opened meanwhile is marked is_test
  day_start time not null default '12:00',
  leave_hours integer not null default 24 check (leave_hours between 0 and 72),
  short_stay text not null default 'one' check (short_stay in ('one', 'none')),
  before_start text not null default 'join' check (before_start in ('join', 'own')),
  alert_percent integer not null default 80 check (alert_percent between 1 and 100),
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now()
);
create table case_file.setting_history (
  id bigint generated always as identity primary key, branch_id uuid not null references case_file.branches(branch_id), what text not null, before jsonb, after jsonb,
  by_id uuid not null references public.admins(id), at timestamptz not null default now()
);
create index setting_history_recent on case_file.setting_history(branch_id, id desc);
create table case_file.classes (
  id integer generated always as identity primary key, branch_id uuid not null references case_file.branches(branch_id), name text not null check (length(btrim(name)) between 2 and 60),
  active boolean not null default true, unique (branch_id, name), unique (id, branch_id)
);
-- never changed: a new price is a new row, so a day keeps the price of its own day
create table case_file.prices (
  id bigint generated always as identity primary key, branch_id uuid not null, class_id integer not null, kind text not null check (kind in ('stay', 'companion', 'day_case')),
  price numeric(12,2) check (price >= 0), by_id uuid not null references public.admins(id), at timestamptz not null default now(), foreign key (class_id, branch_id) references case_file.classes(id, branch_id)
);
create index prices_class on case_file.prices(class_id, kind, id desc);
-- the class of a unit, or of one bed when it differs from its unit
create table case_file.placed (
  id integer generated always as identity primary key, branch_id uuid not null, unit_id integer, bed_id integer unique, class_id integer not null,
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), check ((unit_id is null) <> (bed_id is null)), unique (unit_id),
  foreign key (class_id, branch_id) references case_file.classes(id, branch_id), foreign key (unit_id, branch_id) references inpatient.units(id, branch_id), foreign key (bed_id, branch_id) references inpatient.beds(id, branch_id)
);
alter table case_file.branches enable row level security;
alter table case_file.setting_history enable row level security;
alter table case_file.classes enable row level security;
alter table case_file.prices enable row level security;
alter table case_file.placed enable row level security;
revoke all on case_file.branches, case_file.setting_history, case_file.classes, case_file.prices, case_file.placed from public, anon, authenticated;

create function case_file.switch_time() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin if new.case_on and (tg_op = 'INSERT' or not old.case_on) then new.on_since := now(); end if; return new; end $$;
create trigger switch_time before insert or update of case_on on case_file.branches for each row execute function case_file.switch_time();

-- ───────────────────────── who ─────────────────────────
-- THE door. p_duties null = either duty (reading); otherwise one of them. The super admin has them all, as in the hospital's base. Answers with the caller's id.
create function case_file.access(p_branch uuid, p_duties text[] default null) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if p_branch is null or not public.can_see_branch(p_branch) or not exists (select 1 from case_file.branches c join inpatient.settings i on i.branch_id = c.branch_id and i.inpatient_on where c.branch_id = p_branch and c.case_on)
    then raise exception 'ملفات الحالات غير متاحة في هذا الفرع' using errcode = '42501'; end if;
  if not hospital.has_duty(p_branch, coalesce(p_duties, array['patient_accounts', 'hospital_cash'])) then raise exception 'ليس لديك صلاحية على هذا الإجراء' using errcode = '42501'; end if;
  if not public.patient_branch_ok(p_branch) then raise exception 'اختر المستشفى من «الفرع» أعلى الشاشة' using errcode = '42501'; end if;
  return me;
end $$;
create function case_file.setup_access(p_branch uuid) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is not null and not public.has_role('super_admin') then raise exception 'الإعداد للسوبر أدمن فقط' using errcode = '42501'; end if;
  return case_file.access(p_branch);
end $$;
create function case_file.remember(p_branch uuid, p_me uuid, p_what text, p_before jsonb, p_after jsonb) returns void language sql security definer set search_path = pg_catalog, public as $$
  insert into case_file.setting_history(branch_id, what, before, after, by_id) values (p_branch, p_what, p_before, p_after, p_me) $$;

-- ───────────────────────── the rule of the days ─────────────────────────
-- the hospital day a moment falls in, by its date: with 12:00, 11:59 is still yesterday's day
create function case_file.day_of(p_branch uuid, p_at timestamptz) returns date language sql stable security definer set search_path = pg_catalog, public as $$
  select ((p_at at time zone 'Africa/Cairo') - (day_start - time '00:00'))::date from case_file.branches where branch_id = p_branch $$;
create function case_file.day_starts(p_branch uuid, p_day date) returns timestamptz language sql stable security definer set search_path = pg_catalog, public as $$
  select (p_day + day_start) at time zone 'Africa/Cairo' from case_file.branches where branch_id = p_branch $$;
-- every hospital day between two moments, whether it counts, and why. p_gone = the patient left at p_to; otherwise p_to is now
create function case_file.days(p_branch uuid, p_from timestamptz, p_to timestamptz, p_gone boolean) returns table (day date, at timestamptz, counted boolean, why text) language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s case_file.branches; a date; z date; enough boolean; h text;
begin
  select * into strict s from case_file.branches where branch_id = p_branch;
  a := case_file.day_of(p_branch, p_from); h := to_char(p_from at time zone 'Africa/Cairo', 'HH24:MI');
  if s.before_start = 'join' then a := (p_from at time zone 'Africa/Cairo')::date; end if;                                                  -- before noon: the day that starts that noon
  z := greatest(a, case_file.day_of(p_branch, p_to)); enough := p_to >= p_from + make_interval(hours => s.leave_hours);
  for day in select g::date from generate_series(a::timestamp, z::timestamp, interval '1 day') g loop
    at := greatest(p_from, case_file.day_starts(p_branch, day));
    if day = a then
      counted := s.short_stay = 'one' or enough;
      why := 'يوم الدخول، ' || h || case when counted then '' else ': لم تمر ' || s.leave_hours || ' ساعة على الدخول' end;
      if s.before_start = 'join' and p_from < case_file.day_starts(p_branch, a) then why := why || '، وما قبل ' || to_char(s.day_start, 'HH24:MI') || ' ضمنه'; end if;
    elsif day = z then
      counted := enough;
      why := case when p_gone then 'يوم الخروج، ' || to_char(p_to at time zone 'Africa/Cairo', 'HH24:MI') else 'اليوم الحالي' end || case when enough then ': مرّت ' else ': لم تمر ' end || s.leave_hours || ' ساعة على الدخول';
    else counted := true; why := 'يوم كامل من ' || to_char(s.day_start, 'HH24:MI') || ' إلى ' || to_char(s.day_start, 'HH24:MI');
    end if;
    return next;
  end loop;
end $$;

-- ───────────────────────── classes and prices ─────────────────────────
create function case_file.class_of(p_bed integer) returns integer language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select class_id from case_file.placed where bed_id = p_bed), (select x.class_id from case_file.placed x join inpatient.beds d on d.unit_id = x.unit_id where d.id = p_bed)) $$;
-- the class where the patient lay at a moment
create function case_file.class_at(p_stay uuid, p_at timestamptz) returns integer language sql stable security definer set search_path = pg_catalog, public as $$
  select case_file.class_of(bed_id) from inpatient.stay_beds where stay_id = p_stay order by (started_at <= p_at and (ended_at is null or ended_at > p_at)) desc, abs(extract(epoch from started_at - p_at)), id limit 1 $$;
-- the price in force at a moment. None yet = the first one set afterwards: a line without a price takes it. null = still none
create function case_file.price_at(p_class integer, p_kind text, p_at timestamptz) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select price from case_file.prices where class_id = p_class and kind = p_kind and at <= p_at order by id desc limit 1),
                  (select price from case_file.prices where class_id = p_class and kind = p_kind and at > p_at and price is not null order by id limit 1)) $$;
create function case_file.price_now(p_class integer, p_kind text) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select price from case_file.prices where class_id = p_class and kind = p_kind order by id desc limit 1 $$;

-- ───────────────────────── the screens' own functions ─────────────────────────
create function case_file.head(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('now', now(), 'today', hospital.day(now()), 'branch', jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', i.color), 'setup_mode', b.setup_mode,
    'me', jsonb_build_object('id', public.my_admin_id(), 'name', hospital.who(public.my_admin_id())),
    'can', jsonb_build_object('accounts', hospital.has_duty(p_branch, array['patient_accounts']), 'cash', hospital.has_duty(p_branch, array['hospital_cash']), 'setup', public.has_role('super_admin')),
    'rules', jsonb_build_object('day_start', to_char(b.day_start, 'HH24:MI'), 'leave_hours', b.leave_hours, 'short_stay', b.short_stay, 'before_start', b.before_start, 'alert_percent', b.alert_percent))
    from case_file.branches b join inpatient.settings i on i.branch_id = b.branch_id join clinic_finance.branch_list l on l.id = b.branch_id where b.branch_id = p_branch $$;
-- the branches where the caller may open the case files now. The dashboard asks this; an empty list = nothing is shown
create function public.case_file_home() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name_ar) order by l.sort, l.name_ar), '[]') from case_file.branches b join inpatient.settings i on i.branch_id = b.branch_id and i.inpatient_on
    join clinic_finance.branch_list l on l.id = b.branch_id where b.case_on and public.can_see_branch(b.branch_id) and hospital.has_duty(b.branch_id, array['patient_accounts', 'hospital_cash']));
end $$;

create function case_file.setup_board(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case_file.head(p_branch) || jsonb_build_object(
    'classes', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'active', c.active, 'stay', case_file.price_now(c.id, 'stay'), 'companion', case_file.price_now(c.id, 'companion'), 'day_case', case_file.price_now(c.id, 'day_case')) order by c.id), '[]')
      from case_file.classes c where c.branch_id = p_branch),
    'units', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'name', u.name, 'class_id', (select class_id from case_file.placed where unit_id = u.id),
        'beds', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'class_id', (select class_id from case_file.placed where bed_id = d.id)) order by d.sort, d.id), '[]') from inpatient.beds d where d.unit_id = u.id)) order by u.sort, u.id), '[]')
      from inpatient.units u where u.branch_id = p_branch and u.counted),
    'duties', (select jsonb_agg(jsonb_build_object('code', d.code, 'name', d.name, 'people', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'admin_id', a.admin_id, 'name', hospital.who(a.admin_id)) order by a.id), '[]')
        from hospital.assignments a where a.branch_id = p_branch and a.duty = d.code and a.ended_at is null)) order by d.sort) from hospital.duties d where d.code in ('patient_accounts', 'hospital_cash')),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.name), '[]') from public.admins m where m.active and m.role <> 'ai_assistant'
        and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch))),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', x.at, 'by', hospital.who(x.by_id), 'what', x.what, 'before', x.before, 'after', x.after) order by x.id desc), '[]') from (select * from case_file.setting_history where branch_id = p_branch order by id desc limit 60) x)) $$;
create function public.case_file_setup(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform case_file.setup_access(p_branch); return case_file.setup_board(p_branch); end $$;
create function public.case_file_setup_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := case_file.setup_access(p_branch); s case_file.branches; c case_file.classes; a hospital.assignments; t text; k text; v numeric; was jsonb; now_ jsonb; v_unit integer; v_bed integer; n integer;
begin
  select * into s from case_file.branches where branch_id = p_branch for update;
  if p_action = 'rules' then
    if coalesce(p->>'day_start', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' then raise exception 'اكتب بداية اليوم مثل 12:00'; end if;
    perform hospital.num(p->>'leave_hours', 0, 72, 'اكتب عدد الساعات من 0 إلى 72'); perform hospital.num(p->>'alert_percent', 1, 100, 'اكتب نسبة التنبيه من 1 إلى 100');
    if p->>'leave_hours' !~ '^\d+$' or p->>'alert_percent' !~ '^\d+$' then raise exception 'اكتب أرقامًا صحيحة'; end if;
    perform hospital.pick(p->>'short_stay', array['one', 'none'], 'اختر حساب الإقامة القصيرة'); perform hospital.pick(p->>'before_start', array['join', 'own'], 'اختر حساب ما قبل بداية اليوم');
    was := case_file.head(p_branch)->'rules';
    update case_file.branches set day_start = (p->>'day_start')::time, leave_hours = (p->>'leave_hours')::int, short_stay = p->>'short_stay', before_start = p->>'before_start', alert_percent = (p->>'alert_percent')::int, updated_by = me, updated_at = now() where branch_id = p_branch;
    now_ := case_file.head(p_branch)->'rules'; if now_ is distinct from was then perform case_file.remember(p_branch, me, 'rules', was, now_); end if;

  elsif p_action = 'class' then                                              -- a class and its three prices. An empty price = none
    t := hospital.need(p->>'name', 2, 60, 'اكتب اسم الدرجة');
    if exists (select 1 from case_file.classes where branch_id = p_branch and name = t and id::text is distinct from nullif(p->>'id', '')) then raise exception 'توجد درجة بنفس الاسم'; end if;
    if coalesce(p->>'id', '') = '' then insert into case_file.classes(branch_id, name) values (p_branch, t) returning * into c;
    else
      select * into c from case_file.classes where id::text = p->>'id' and branch_id = p_branch for update; if not found then raise exception 'الدرجة غير موجودة'; end if;
      if jsonb_typeof(p->'active') is distinct from 'boolean' then raise exception 'اختر حالة الدرجة'; end if;
      if not (p->>'active')::boolean and exists (select 1 from case_file.placed where class_id = c.id) then raise exception 'الدرجة مستخدمة في وحدة أو سرير. غيّرها هناك أولًا'; end if;
      was := jsonb_build_object('name', c.name, 'active', c.active);
      update case_file.classes set name = t, active = (p->>'active')::boolean where id = c.id returning * into c;
    end if;
    now_ := jsonb_build_object('name', c.name, 'active', c.active);
    foreach k in array array['stay', 'companion', 'day_case'] loop
      v := case when coalesce(btrim(p->>k), '') = '' then null else round(hospital.num(p->>k, 0, 9999999, 'اكتب السعر بالأرقام'), 2) end;
      if was is not null then was := was || jsonb_build_object(k, case_file.price_now(c.id, k)); end if; now_ := now_ || jsonb_build_object(k, v);
      if v is distinct from case_file.price_now(c.id, k) then insert into case_file.prices(branch_id, class_id, kind, price, by_id) values (p_branch, c.id, k, v, me); end if;
    end loop;
    if now_ is distinct from was then perform case_file.remember(p_branch, me, 'class', was, now_); end if;

  elsif p_action = 'place' then                                              -- the class of a unit, or of one bed. Empty = none (a bed goes back to its unit's class)
    if coalesce(p->>'bed_id', '') <> '' then select id into v_bed from inpatient.beds where id::text = p->>'bed_id' and branch_id = p_branch;
    else select id into v_unit from inpatient.units where id::text = p->>'unit_id' and branch_id = p_branch; end if;
    if v_bed is null and v_unit is null then raise exception 'اختر الوحدة أو السرير'; end if;
    if coalesce(p->>'class_id', '') <> '' then select * into c from case_file.classes where id::text = p->>'class_id' and branch_id = p_branch and active; if not found then raise exception 'اختر الدرجة'; end if; end if;
    select x.class_id into n from case_file.placed x where x.bed_id = v_bed or x.unit_id = v_unit;
    if n is distinct from c.id then
      delete from case_file.placed where bed_id = v_bed or unit_id = v_unit;
      if c.id is not null then insert into case_file.placed(branch_id, unit_id, bed_id, class_id, by_id) values (p_branch, v_unit, v_bed, c.id, me); end if;
      t := coalesce((select u.name || ' · ' || d.name from inpatient.beds d join inpatient.units u on u.id = d.unit_id where d.id = v_bed), (select name from inpatient.units where id = v_unit));
      perform case_file.remember(p_branch, me, 'place', jsonb_build_object('place', t, 'class', (select name from case_file.classes where id = n)), jsonb_build_object('place', t, 'class', c.name));
    end if;

  elsif p_action = 'assign' then
    select name into k from hospital.duties where code = p->>'duty' and code in ('patient_accounts', 'hospital_cash'); if not found then raise exception 'اختر المهمة'; end if;
    select m.name into t from public.admins m where m.id::text = p->>'admin_id' and m.active and m.role <> 'ai_assistant' and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch));
    if not found then raise exception 'اختر شخصًا يعمل في هذا الفرع'; end if;
    if exists (select 1 from hospital.assignments where branch_id = p_branch and duty = p->>'duty' and admin_id::text = p->>'admin_id' and ended_at is null) then raise exception 'المهمة مسجلة لهذا الشخص'; end if;
    insert into hospital.assignments(branch_id, duty, admin_id, given_by) values (p_branch, p->>'duty', (p->>'admin_id')::uuid, me);
    perform case_file.remember(p_branch, me, 'assign', null, jsonb_build_object('duty', k, 'person', t));

  elsif p_action = 'unassign' then
    update hospital.assignments set ended_at = now(), ended_by = me where id::text = p->>'id' and branch_id = p_branch and duty in ('patient_accounts', 'hospital_cash') and ended_at is null returning * into a;
    if not found then raise exception 'المهمة انتهت من قبل'; end if;
    perform case_file.remember(p_branch, me, 'unassign', jsonb_build_object('duty', (select name from hospital.duties where code = a.duty), 'person', hospital.who(a.admin_id)), null);
  else raise exception 'إجراء غير معروف';
  end if;
  return case_file.setup_board(p_branch);
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on function case_file.switch_time() from public, anon, authenticated;
revoke all on function case_file.access(uuid, text[]) from public, anon, authenticated;
revoke all on function case_file.setup_access(uuid) from public, anon, authenticated;
revoke all on function case_file.remember(uuid, uuid, text, jsonb, jsonb) from public, anon, authenticated;
revoke all on function case_file.day_of(uuid, timestamptz) from public, anon, authenticated;
revoke all on function case_file.day_starts(uuid, date) from public, anon, authenticated;
revoke all on function case_file.days(uuid, timestamptz, timestamptz, boolean) from public, anon, authenticated;
revoke all on function case_file.class_of(integer) from public, anon, authenticated;
revoke all on function case_file.class_at(uuid, timestamptz) from public, anon, authenticated;
revoke all on function case_file.price_at(integer, text, timestamptz) from public, anon, authenticated;
revoke all on function case_file.price_now(integer, text) from public, anon, authenticated;
revoke all on function case_file.head(uuid) from public, anon, authenticated;
revoke all on function case_file.setup_board(uuid) from public, anon, authenticated;
revoke all on function public.case_file_home() from public, anon;
revoke all on function public.case_file_setup(uuid) from public, anon;
revoke all on function public.case_file_setup_act(uuid, text, jsonb) from public, anon;
grant execute on function public.case_file_home(), public.case_file_setup(uuid), public.case_file_setup_act(uuid, text, jsonb) to authenticated;
-- grant-decision: case_file.switch_time
-- grant-decision: case_file.access
-- grant-decision: case_file.setup_access
-- grant-decision: case_file.remember
-- grant-decision: case_file.day_of
-- grant-decision: case_file.day_starts
-- grant-decision: case_file.days
-- grant-decision: case_file.class_of
-- grant-decision: case_file.class_at
-- grant-decision: case_file.price_at
-- grant-decision: case_file.price_now
-- grant-decision: case_file.head
-- grant-decision: case_file.setup_board
-- grant-decision: public.case_file_home
-- grant-decision: public.case_file_setup
-- grant-decision: public.case_file_setup_act

-- the first hospital: its row, switched OFF
insert into case_file.branches(branch_id, case_on) values ('b0000000-0000-4000-8000-000000000002', false);

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('case_file.accounts') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('case_file.placed') is null or to_regclass('hospital.charges') is null or to_regclass('lab_rad.orders') is null then raise exception 'طبّق 20261231100000 وملفات المستشفى والمعمل الأول'; end if;
end $$;

-- ───────────────────────── tables ─────────────────────────
create table case_file.accounts (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references case_file.branches(branch_id), stay_id uuid not null unique, patient_id uuid not null references public.patients(id),
  opened_at timestamptz not null, is_test boolean not null, created_at timestamptz not null default now(),
  payer_share numeric(5,2) check (payer_share between 0 and 100),              -- the payer's percentage of this stay. null = nobody typed it
  limit_amount numeric(12,2) check (limit_amount > 0), limit_days integer check (limit_days between 1 and 999),   -- what the payer approved
  unique (id, branch_id), foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id)
);
create table case_file.companions (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, account_id uuid not null, name text not null check (length(btrim(name)) between 2 and 120),
  bearer text not null check (bearer in ('patient', 'payer')), from_at timestamptz not null, to_at timestamptz check (to_at >= from_at),
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), ended_by uuid references public.admins(id), check ((to_at is null) = (ended_by is null)),
  foreign key (account_id, branch_id) references case_file.accounts(id, branch_id)
);
create unique index companions_one_open on case_file.companions(account_id) where to_at is null;
create table case_file.lines (
  id bigint generated always as identity primary key, branch_id uuid not null, account_id uuid not null,
  source text not null check (source in ('day', 'companion', 'kitchen', 'supplies', 'lab', 'radiology', 'operation', 'manual')), ref text,   -- ref = the row of the source; null = by hand
  grp text not null check (grp in ('stay', 'medical', 'supplies', 'drugs', 'lab', 'radiology', 'theatre', 'doctors', 'companion', 'room', 'other')),
  name text not null check (length(btrim(name)) between 1 and 200), detail text not null default '', qty numeric(12,3) not null, unit_price numeric(12,2), amount numeric(12,2),   -- amount null = no price: not counted
  class_id integer references case_file.classes(id), bearer text not null check (bearer in ('coverage', 'patient', 'payer')),
  state text not null default 'on' check (state in ('on', 'waiting', 'refused')), reversed boolean not null default false,
  reverses bigint unique references case_file.lines(id), corrects bigint references case_file.lines(id),
  at timestamptz not null, by_id uuid references public.admins(id), created_at timestamptz not null default now(), reason text not null default '' check (length(reason) <= 500),
  decided_by uuid references public.admins(id), decided_at timestamptz, decide_note text not null default '' check (length(decide_note) <= 500),
  foreign key (account_id, branch_id) references case_file.accounts(id, branch_id), check ((source = 'manual') = (ref is null)),
  check (source <> 'manual' or (by_id is not null and length(btrim(reason)) >= 3 and amount is not null)),
  check (source = 'manual' or state = 'on'), check (source <> 'manual' or state <> 'on' or reverses is not null or (decided_by is not null and decided_by <> by_id)), check (reverses is null or corrects is null)
);
create unique index lines_once on case_file.lines(account_id, source, ref) where reverses is null and not reversed and ref is not null;
create index lines_account on case_file.lines(account_id, id);
create unique index lines_one_open_correction on case_file.lines(corrects) where state = 'waiting';
create table case_file.payments (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, account_id uuid not null, amount numeric(12,2) not null check (amount > 0),
  told text not null check (told in ('patient', 'companion', 'entity')), note text not null default '' check (length(note) <= 500), state text not null default 'waiting' check (state in ('waiting', 'paid', 'cancelled')),
  asked_by uuid not null references public.admins(id), asked_at timestamptz not null default now(),
  received numeric(12,2) check (received > 0), method text check (method in ('cash', 'card', 'transfer')), receipt_no text check (length(btrim(receipt_no)) between 1 and 60), received_by uuid references public.admins(id), received_at timestamptz,
  cancelled_by uuid references public.admins(id), cancelled_at timestamptz, cancel_reason text not null default '' check (length(cancel_reason) <= 500),
  foreign key (account_id, branch_id) references case_file.accounts(id, branch_id), check (state <> 'paid' or received is not null), check (num_nonnulls(received, method, receipt_no, received_by, received_at) in (0, 5)),
  check ((state = 'cancelled') = (cancelled_at is not null)), check (state <> 'cancelled' or length(btrim(cancel_reason)) >= 3)
);
create unique index payments_receipt_once on case_file.payments(branch_id, receipt_no) where state = 'paid';
create index payments_account on case_file.payments(account_id, asked_at);
create table case_file.reviews (
  id bigint generated always as identity primary key, branch_id uuid not null, account_id uuid not null, day date not null, action text not null check (action in ('ok', 'extend', 'payment', 'doctor')),
  told text check (told in ('patient', 'companion', 'entity')), told_at timestamptz, note text not null default '' check (length(note) <= 500), by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  check ((told is null) = (told_at is null)), foreign key (account_id, branch_id) references case_file.accounts(id, branch_id)
);
create index reviews_day on case_file.reviews(account_id, day, id desc);
create table case_file.audit (
  id bigint generated always as identity primary key, branch_id uuid not null, account_id uuid not null, at timestamptz not null default now(), actor_id uuid references public.admins(id),   -- null = by itself
  action text not null, before jsonb, after jsonb, reason text not null default '', foreign key (account_id, branch_id) references case_file.accounts(id, branch_id)
);
create index audit_account on case_file.audit(account_id, id desc);
alter table case_file.accounts enable row level security;
alter table case_file.companions enable row level security;
alter table case_file.lines enable row level security;
alter table case_file.payments enable row level security;
alter table case_file.reviews enable row level security;
alter table case_file.audit enable row level security;
revoke all on case_file.accounts, case_file.companions, case_file.lines, case_file.payments, case_file.reviews, case_file.audit from public, anon, authenticated;

-- nothing is deleted, whoever writes; and what a line says never changes: only its first price, who bears it, the second person's answer, and that an opposite line exists
create function case_file.keep() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'DELETE' then raise exception 'لا يُحذف شيء من الحساب. التصحيح بند جديد'; end if;
  if tg_table_name = 'lines' and ((to_jsonb(new) - array['unit_price', 'amount', 'class_id', 'bearer', 'state', 'reversed', 'decided_by', 'decided_at', 'decide_note']) is distinct from (to_jsonb(old) - array['unit_price', 'amount', 'class_id', 'bearer', 'state', 'reversed', 'decided_by', 'decided_at', 'decide_note'])
      or (old.amount is not null and (new.amount, new.unit_price) is distinct from (old.amount, old.unit_price)) or (old.state <> 'waiting' and new.state <> old.state) or (old.reversed and not new.reversed))
    then raise exception 'لا يتغير بند مسجَّل. التصحيح بند جديد'; end if;
  return new;
end $$;
create trigger keep before update or delete on case_file.lines for each row execute function case_file.keep();
create trigger keep before delete on case_file.accounts for each row execute function case_file.keep();
create trigger keep before delete on case_file.companions for each row execute function case_file.keep();
create trigger keep before delete on case_file.payments for each row execute function case_file.keep();
create trigger keep before delete on case_file.reviews for each row execute function case_file.keep();
create trigger keep before update or delete on case_file.audit for each row execute function case_file.keep();

create function case_file.log(a case_file.accounts, p_me uuid, p_action text, p_before jsonb default null, p_after jsonb default null, p_reason text default '') returns void language sql security definer set search_path = pg_catalog, public as $$
  insert into case_file.audit(branch_id, account_id, actor_id, action, before, after, reason) values (a.branch_id, a.id, p_me, p_action, p_before, p_after, coalesce(p_reason, '')) $$;

-- ───────────────────────── one reading function for each source ─────────────────────────
-- what the account should hold now. ref never changes for the same thing; unit_price null = no price
create type case_file.src as (ref text, grp text, name text, detail text, qty numeric, unit_price numeric, at timestamptz, by_id uuid, bearer text, class_id integer);
-- the days of the stay that count; a day case is one line with its own price
create function case_file.from_days(a case_file.accounts) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select 'day_case', 'stay', 'حالة نهارية', y.procedure_name, 1::numeric, case_file.price_at(c.id, 'day_case', y.started_at), y.started_at, null::uuid, 'coverage', c.id
    from inpatient.stays y cross join lateral (select case_file.class_at(y.id, y.started_at) id) c where y.id = a.stay_id and y.kind = 'day_case'
  union all
  select d.day::text, 'stay', 'يوم إقامة', '', 1, case_file.price_at(c.id, 'stay', d.at), d.at, null, 'coverage', c.id
    from inpatient.stays y cross join lateral case_file.days(a.branch_id, y.started_at, coalesce(y.ended_at, now()), y.ended_at is not null) d cross join lateral (select case_file.class_at(y.id, d.at) id) c
   where y.id = a.stay_id and y.kind = 'stay' and d.counted $$;
-- the companion: a fixed amount by the class of the room, once for each counted day of the patient on which a companion was there; two who followed each other on one day are one amount
create function case_file.from_companion(a case_file.accounts) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select distinct on (d.day) d.day::text, 'companion', 'مرافق', 'الإقامة والوجبات الأساسية', 1::numeric, case_file.price_at(c.id, 'companion', greatest(d.at, m.from_at)), greatest(d.at, m.from_at), m.by_id, m.bearer, c.id
    from case_file.companions m join inpatient.stays y on y.id = a.stay_id cross join lateral case_file.days(a.branch_id, y.started_at, coalesce(y.ended_at, now()), y.ended_at is not null) d
    cross join lateral (select case_file.class_at(y.id, greatest(d.at, m.from_at)) id) c
   where m.account_id = a.id and d.counted and m.from_at < case_file.day_starts(a.branch_id, d.day + 1) and coalesce(m.to_at, 'infinity') > d.at and m.from_at <= now() order by d.day, m.from_at $$;
-- the kitchen's extra orders and what was issued to the room: hospital.charges, read only. Accounts have not decided on an item yet = no price
create function case_file.from_charges(a case_file.accounts, p_service text) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select c.source, case p_service when 'kitchen' then 'companion' else 'room' end, c.name, c.place, c.qty, case when c.payer = 'bill' then c.unit_price end, c.created_at, c.created_by, 'patient', null::integer
    from hospital.charges c where c.stay_id = a.stay_id and c.branch_id = a.branch_id and c.service = p_service and c.cancelled_at is null and (c.payer = 'bill' or c.payer is null) $$;
-- tests and images ordered for the patient while he is inside: lab_rad.orders, read only. An order of the outpatient clinics is not on this account, and a closed one is withdrawn
create function case_file.from_orders(a case_file.accounts, p_kind text) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select o.id::text, p_kind, t.name, o.doctor, 1::numeric, null::numeric, o.created_at, o.created_by, 'coverage', null::integer
    from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id join inpatient.stays y on y.id = a.stay_id
   where o.branch_id = a.branch_id and o.patient_id = a.patient_id and o.source <> 'clinics' and o.status <> 'closed' and (t.kind = 'lab') = (p_kind = 'lab')
     and o.created_at >= y.started_at and (y.ended_at is null or o.created_at <= y.ended_at) $$;
create function case_file.from_source(a case_file.accounts, p_source text) returns setof case_file.src language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  case p_source when 'day' then return query select * from case_file.from_days(a);
    when 'companion' then return query select * from case_file.from_companion(a);
    when 'kitchen', 'supplies' then return query select * from case_file.from_charges(a, p_source);
    when 'lab', 'radiology' then return query select * from case_file.from_orders(a, p_source); end case;
end $$;

-- the opposite line: what the line and its approved corrections come to, with the sign turned
create function case_file.withdraw(a case_file.accounts, p_line bigint, p_me uuid, p_why text) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare l case_file.lines; net numeric;
begin
  update case_file.lines set reversed = true where id = p_line and not reversed and reverses is null returning * into l;
  if not found then return; end if;
  update case_file.lines set state = 'refused', decided_at = now(), decide_note = 'أُلغي البند الأصلي' where corrects = l.id and state = 'waiting';
  select case when l.amount is null and count(*) = 0 then null else coalesce(l.amount, 0) + coalesce(sum(amount), 0) end into net from case_file.lines where corrects = l.id and state = 'on';
  insert into case_file.lines(branch_id, account_id, source, ref, grp, name, detail, qty, amount, class_id, bearer, reverses, at, by_id, reason)
    values (a.branch_id, a.id, l.source, l.ref, l.grp, l.name, l.detail, -l.qty, -net, l.class_id, l.bearer, l.id, now(), p_me, p_why);
  perform case_file.log(a, p_me, 'withdrawn', null, jsonb_build_object('name', l.name, 'amount', -net), p_why);
end $$;
-- brings one account up to date. Running it twice changes nothing
create function case_file.sync(p_account uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; s text; l record;
begin
  select * into strict a from case_file.accounts where id = p_account for update;
  foreach s in array array['day', 'companion', 'kitchen', 'supplies', 'lab', 'radiology'] loop
    for l in select x.id from case_file.lines x where x.account_id = a.id and x.source = s and x.reverses is null and not x.reversed and not exists (select 1 from case_file.from_source(a, s) d where d.ref = x.ref) order by x.id loop
      perform case_file.withdraw(a, l.id, null, case s when 'day' then 'تغيّر حساب الأيام' when 'companion' then 'تغيّرت مدة المرافق أو حساب الأيام' else 'أُلغي من مصدره' end);
    end loop;
    insert into case_file.lines(branch_id, account_id, source, ref, grp, name, detail, qty, unit_price, amount, class_id, bearer, at, by_id)
      select a.branch_id, a.id, s, d.ref, d.grp, d.name, d.detail, d.qty, d.unit_price, round(d.qty * d.unit_price, 2), d.class_id, d.bearer, d.at, d.by_id from case_file.from_source(a, s) d order by d.at, d.ref
      on conflict (account_id, source, ref) where reverses is null and not reversed and ref is not null do nothing;
    -- a price that came later: only a line that has none, and that accounts did not price by a correction
    for l in update case_file.lines x set unit_price = d.unit_price, amount = round(x.qty * d.unit_price, 2), class_id = coalesce(x.class_id, d.class_id) from case_file.from_source(a, s) d
      where x.account_id = a.id and x.source = s and x.ref = d.ref and x.reverses is null and not x.reversed and x.amount is null and d.unit_price is not null
        and not exists (select 1 from case_file.lines k where k.corrects = x.id and k.state <> 'refused') returning x.name, x.amount loop
      perform case_file.log(a, null, 'priced', null, jsonb_build_object('name', l.name, 'amount', l.amount));
    end loop;
  end loop;
end $$;
-- an account for every stay of the branch that needs one, then the lines of those that may still move. An account that another person is updating now is left to him
create function case_file.sync_branch(p_branch uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare v uuid;
begin
  insert into case_file.accounts(branch_id, stay_id, patient_id, opened_at, is_test)
    select y.branch_id, y.id, y.patient_id, y.started_at, y.is_test or s.setup_mode from inpatient.stays y join case_file.branches s on s.branch_id = y.branch_id
     where y.branch_id = p_branch and (y.ended_at is null or y.ended_at >= s.on_since) on conflict (stay_id) do nothing;
  for v in select a.id from case_file.accounts a join inpatient.stays y on y.id = a.stay_id where a.branch_id = p_branch and (y.ended_at is null or y.ended_at > now() - interval '3 days') order by a.id for update of a skip locked loop
    perform case_file.sync(v);
  end loop;
end $$;

-- ───────────────────────── the door for operations (built apart; nothing calls it today) ─────────────────────────
-- An operation, its package, an item used in it or its fees reach the account ONLY through here, inside the server: no client can call it.
--   select case_file.operation_line('<stay>', '<the row of the operation, never the same twice>', 'باقة عملية تجريبية', 'theatre', 1, null, now(), '<who recorded it>');
--   p_group: theatre · supplies · drugs · doctors · medical. p_unit_price null = a line without a price that waits for accounts; never send a guess.
--   The same p_ref again adds nothing. p_withdraw => 'the reason' puts the opposite line when the operation cancels it.
-- Answers with the line's id; null = the stay has no account (the switch is off).
create function case_file.operation_line(p_stay uuid, p_ref text, p_name text, p_group text, p_qty numeric, p_unit_price numeric, p_at timestamptz, p_by uuid, p_withdraw text default null) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; l case_file.lines; b uuid;
begin
  select y.branch_id into b from inpatient.stays y join case_file.branches s on s.branch_id = y.branch_id and s.case_on where y.id = p_stay;
  if not found then return null; end if;
  if coalesce(btrim(p_ref), '') = '' then raise exception 'مرجع العملية مطلوب'; end if;
  perform case_file.sync_branch(b);
  select * into a from case_file.accounts where stay_id = p_stay for update; if not found then return null; end if;
  select * into l from case_file.lines where account_id = a.id and source = 'operation' and ref = p_ref and reverses is null and not reversed;
  if p_withdraw is not null then if l.id is not null then perform case_file.withdraw(a, l.id, p_by, p_withdraw); end if; return l.id; end if;
  if l.id is not null then return l.id; end if;
  perform hospital.pick(p_group, array['theatre', 'supplies', 'drugs', 'doctors', 'medical'], 'مجموعة البند غير معروفة');
  if p_qty is null or p_qty <= 0 or p_unit_price < 0 then raise exception 'العدد أو السعر غير صحيح'; end if;
  insert into case_file.lines(branch_id, account_id, source, ref, grp, name, qty, unit_price, amount, bearer, at, by_id) values (a.branch_id, a.id, 'operation', p_ref, p_group, p_name, p_qty, p_unit_price, round(p_qty * p_unit_price, 2), 'coverage', p_at, p_by) returning * into l;
  return l.id;
end $$;

-- ───────────────────────── sums ─────────────────────────
-- the two parts of every line that counts. Both null = the payer's percentage is not known yet
create function case_file.parts(a case_file.accounts) returns table (id bigint, payer numeric, patient numeric) language sql stable security definer set search_path = pg_catalog, public as $$
  select l.id, p.v, l.amount - p.v from case_file.lines l join inpatient.stays y on y.id = a.stay_id
    cross join lateral (select case when y.payer = 'cash' or l.bearer = 'patient' then 0 when l.bearer = 'payer' then l.amount else round(l.amount * a.payer_share / 100, 2) end v) p
   where l.account_id = a.id and l.state = 'on' and l.amount is not null $$;
create function case_file.sums(a case_file.accounts) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare y inpatient.stays; t numeric; e numeric; p numeric; n_un integer; n_wait integer; paid numeric; v_days integer; used integer; lim integer;
begin
  select * into strict y from inpatient.stays where id = a.stay_id; select alert_percent into strict lim from case_file.branches where branch_id = a.branch_id;
  select coalesce(sum(l.amount), 0), coalesce(sum(x.payer), 0), coalesce(sum(x.patient), 0) into t, e, p from case_file.lines l join case_file.parts(a) x on x.id = l.id;
  select count(*) filter (where l.state = 'on' and l.amount is null and not l.reversed and l.reverses is null and not exists (select 1 from case_file.lines k where k.corrects = l.id and k.state = 'on')), count(*) filter (where l.state = 'waiting') into n_un, n_wait from case_file.lines l where l.account_id = a.id;
  select coalesce(sum(z.received), 0) into paid from case_file.payments z where z.account_id = a.id and z.state = 'paid';
  select count(*) into v_days from case_file.lines l where l.account_id = a.id and l.source = 'day' and l.reverses is null and not l.reversed;
  -- the used share: of the approval (its amount or its days, whichever is further), or of what a cash patient paid
  used := case when y.payer = 'cash' then case when paid > 0 then floor(p * 100 / paid) end else greatest(floor(e * 100 / a.limit_amount), floor(v_days * 100.0 / a.limit_days)) end;
  return jsonb_build_object('total', t, 'payer', e, 'patient', p, 'unsplit', t - e - p, 'unpriced', n_un, 'waiting', n_wait, 'paid', paid, 'left', p - paid, 'days', v_days, 'used', used, 'alert', coalesce(used >= lim, false),
    'share', a.payer_share, 'limit_amount', a.limit_amount, 'limit_days', a.limit_days);
end $$;
create function case_file.file_row(a case_file.accounts) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', a.id, 'stay_id', y.id, 'patient', p.full_name, 'file_no', p.patient_code, 'place', g.place, 'class', (select name from case_file.classes where id = case_file.class_of(g.bed_id)), 'kind', y.kind, 'payer_kind', y.payer, 'payer_name', case when y.source = 'entity' then y.source_name else '' end,
      'started_at', y.started_at, 'expected_end', y.expected_end, 'ended_at', y.ended_at, 'is_test', a.is_test, 'sums', case_file.sums(a),
      'review', (select jsonb_build_object('action', r.action, 'told', r.told, 'told_at', r.told_at, 'note', r.note, 'by', hospital.who(r.by_id), 'at', r.at) from case_file.reviews r where r.account_id = a.id and r.day = hospital.day(now()) order by r.id desc limit 1))
    from inpatient.stays y join public.patients p on p.id = y.patient_id and p.branch_id = a.branch_id
    left join lateral (select b.bed_id, u.name || ' · ' || d.name place from inpatient.stay_beds b join inpatient.beds d on d.id = b.bed_id join inpatient.units u on u.id = d.unit_id where b.stay_id = y.id order by b.started_at desc, b.id desc limit 1) g on true where y.id = a.stay_id $$;

-- ───────────────────────── reading ─────────────────────────
create function case_file.pay_row(z case_file.payments) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', z.id, 'account', z.account_id, 'amount', z.amount, 'told', z.told, 'note', z.note, 'state', z.state, 'asked_by', hospital.who(z.asked_by), 'asked_at', z.asked_at, 'received', z.received, 'method', z.method, 'receipt', z.receipt_no,
    'received_by', hospital.who(z.received_by), 'received_at', z.received_at, 'cancelled_by', hospital.who(z.cancelled_by), 'cancelled_at', z.cancelled_at, 'cancel_reason', z.cancel_reason) $$;
-- accounts see the files; the cash duty sees only what it must collect and what it collected this week, with no line and no total
create function case_file.board(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare b jsonb := case_file.head(p_branch);
begin
  if (b #>> '{can,accounts}')::boolean then
    b := b || jsonb_build_object('files', (select coalesce(jsonb_agg(case_file.file_row(a) order by y.ended_at desc nulls first, y.started_at desc, a.id), '[]') from case_file.accounts a join inpatient.stays y on y.id = a.stay_id where a.branch_id = p_branch and (y.ended_at is null or y.ended_at > now() - interval '30 days')));
  end if;
  if (b #>> '{can,cash}')::boolean then
    b := b || jsonb_build_object('cash', (select coalesce(jsonb_agg(case_file.pay_row(z) || jsonb_build_object('patient', p.full_name, 'file_no', p.patient_code) order by z.state = 'waiting' desc, coalesce(z.received_at, z.asked_at) desc), '[]')
      from case_file.payments z join case_file.accounts a on a.id = z.account_id join public.patients p on p.id = a.patient_id and p.branch_id = p_branch where z.branch_id = p_branch and (z.state = 'waiting' or z.received_at > now() - interval '7 days')));
  end if;
  return b;
end $$;
create function case_file.one(a case_file.accounts) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with x as (select l.*, q.payer, q.patient from case_file.lines l left join case_file.parts(a) q on q.id = l.id where l.account_id = a.id)
  select case_file.file_row(a) || jsonb_build_object('doctor', y.doctor, 'source', y.source, 'source_name', y.source_name, 'procedure', y.procedure_name,
    'groups', (select coalesce(jsonb_agg(jsonb_build_object('grp', g.grp, 'total', g.t, 'payer', g.e, 'patient', g.p, 'unsplit', g.u, 'n', g.n)), '[]') from (select grp, sum(amount) filter (where state = 'on') t, coalesce(sum(payer), 0) e, coalesce(sum(patient), 0) p, bool_or(state = 'on' and amount is not null and payer is null) u, count(*) n from x group by grp) g),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'grp', x.grp, 'source', x.source, 'ref', case when x.source = 'companion' or (x.source = 'day' and x.ref <> 'day_case') then x.ref end, 'name', x.name, 'detail', x.detail, 'qty', x.qty, 'unit_price', x.unit_price, 'amount', x.amount, 'payer', x.payer, 'patient', x.patient,
        'class', (select name from case_file.classes where id = x.class_id), 'bearer', x.bearer, 'state', x.state, 'reversed', x.reversed, 'reverses', x.reverses, 'corrects', x.corrects, 'at', x.at, 'by', hospital.who(x.by_id), 'mine', x.by_id = public.my_admin_id(), 'reason', x.reason,
        'decided_by', hospital.who(x.decided_by), 'decided_at', x.decided_at, 'decide_note', x.decide_note) order by x.at, x.id), '[]') from x),
    'day_list', case when y.kind = 'stay' then (select jsonb_agg(jsonb_build_object('day', d.day, 'counted', d.counted, 'why', d.why) order by d.day) from case_file.days(a.branch_id, y.started_at, coalesce(y.ended_at, now()), y.ended_at is not null) d) else '[]' end,
    'companions', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'bearer', m.bearer, 'from', m.from_at, 'to', m.to_at, 'by', hospital.who(m.by_id)) order by m.from_at), '[]') from case_file.companions m where m.account_id = a.id),
    'payments', (select coalesce(jsonb_agg(case_file.pay_row(z) order by z.asked_at desc), '[]') from case_file.payments z where z.account_id = a.id),
    'reviews', (select coalesce(jsonb_agg(jsonb_build_object('day', r.day, 'action', r.action, 'told', r.told, 'told_at', r.told_at, 'note', r.note, 'by', hospital.who(r.by_id), 'at', r.at) order by r.id desc), '[]') from case_file.reviews r where r.account_id = a.id),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', u.at, 'by', hospital.who(u.actor_id), 'action', u.action, 'before', u.before, 'after', u.after, 'reason', u.reason) order by u.id desc), '[]') from (select * from case_file.audit where account_id = a.id order by id desc limit 100) u))
    from inpatient.stays y where y.id = a.stay_id $$;
create function public.case_file(p_branch uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
begin perform case_file.access(p_branch); perform case_file.sync_branch(p_branch); return case_file.board(p_branch); end $$;
create function public.case_file_one(p_branch uuid, p_account uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts;
begin
  perform case_file.access(p_branch, array['patient_accounts']);
  select * into a from case_file.accounts where id = p_account and branch_id = p_branch; if not found then raise exception 'الملف غير موجود' using errcode = '42501'; end if;
  perform case_file.sync(a.id); return case_file.one(a);
end $$;

-- ───────────────────────── writing ─────────────────────────
create function public.case_file_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; a case_file.accounts; y inpatient.stays; l case_file.lines; m case_file.companions; z case_file.payments; t text; v numeric; q numeric; f timestamptz; b jsonb; was jsonb;
begin
  me := case_file.access(p_branch, case when p_action in ('receive', 'void') then array['hospital_cash'] else array['patient_accounts'] end);
  select * into a from case_file.accounts where id::text = p->>'account' and branch_id = p_branch for update;
  if not found then raise exception 'الملف غير موجود'; end if;
  select * into y from inpatient.stays where id = a.stay_id;
  if p_action <> 'receive' and p_action <> 'void' then perform case_file.sync(a.id); end if;

  if p_action = 'terms' then                                                 -- the payer's percentage, and what it approved: an amount, days, or both
    if y.payer = 'cash' then raise exception 'المريض نقدي: لا توجد جهة لها موافقة'; end if;
    if coalesce(btrim(p->>'share'), '') <> '' then v := round(hospital.num(p->>'share', 0, 100, 'اكتب نسبة الجهة من 0 إلى 100'), 2); end if;
    if coalesce(btrim(p->>'amount'), '') <> '' then q := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب مبلغ الموافقة بالأرقام'), 2); end if;
    if coalesce(btrim(p->>'days'), '') <> '' and p->>'days' !~ '^[1-9]\d{0,2}$' then raise exception 'اكتب عدد الأيام من 1 إلى 999'; end if;
    was := jsonb_build_object('share', a.payer_share, 'amount', a.limit_amount, 'days', a.limit_days); b := jsonb_build_object('share', v, 'amount', q, 'days', nullif(p->>'days', '')::int);
    if b = was then raise exception 'لم يتغيّر شيء'; end if;
    if was <> '{"share":null,"amount":null,"days":null}' then t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب التغيير'); else t := left(btrim(coalesce(p->>'reason', '')), 500); end if;
    update case_file.accounts set payer_share = v, limit_amount = q, limit_days = nullif(p->>'days', '')::int where id = a.id returning * into a;
    perform case_file.log(a, me, 'terms', was, b, t);

  elsif p_action = 'companion' then
    t := hospital.need(p->>'name', 2, 120, 'اكتب اسم المرافق'); perform hospital.pick(p->>'bearer', array['patient', 'payer'], 'اختر على حساب من');
    if y.payer = 'cash' and p->>'bearer' = 'payer' then raise exception 'المريض نقدي: المرافق على المريض'; end if;
    if y.ended_at is not null then raise exception 'خرج المريض'; end if;
    if exists (select 1 from case_file.companions where account_id = a.id and to_at is null) then raise exception 'يوجد مرافق على الحساب الآن'; end if;
    f := inpatient.at(p->>'from'); if f > now() + interval '10 minutes' then raise exception 'وقت البداية لم يأت بعد'; end if; f := least(greatest(f, y.started_at), now());
    if exists (select 1 from case_file.companions where account_id = a.id and to_at > f) then raise exception 'يوجد مرافق آخر في هذا الوقت'; end if;
    insert into case_file.companions(branch_id, account_id, name, bearer, from_at, by_id) values (p_branch, a.id, t, p->>'bearer', f, me);
    perform case_file.log(a, me, 'companion', null, jsonb_build_object('name', t, 'from', f, 'bearer', p->>'bearer')); perform case_file.sync(a.id);
  elsif p_action = 'companion_end' then
    select * into m from case_file.companions where account_id = a.id and to_at is null for update; if not found then raise exception 'لا يوجد مرافق الآن'; end if;
    f := inpatient.at(p->>'to'); if f < m.from_at - interval '1 minute' or f > now() + interval '10 minutes' then raise exception 'وقت الخروج يكون بعد البداية وليس في المستقبل'; end if; f := greatest(least(f, now()), m.from_at);
    update case_file.companions set to_at = f, ended_by = me where id = m.id;
    perform case_file.log(a, me, 'companion_end', null, jsonb_build_object('name', m.name, 'to', f)); perform case_file.sync(a.id);

  elsif p_action = 'manual' then                                             -- it waits: another person of the same duty approves it
    t := hospital.need(p->>'name', 2, 200, 'اكتب اسم الخدمة أو الصنف'); perform hospital.pick(p->>'grp', array['stay', 'medical', 'supplies', 'drugs', 'lab', 'radiology', 'theatre', 'doctors', 'companion', 'room', 'other'], 'اختر المجموعة');
    q := hospital.num(p->>'qty', 0.001, 9999, 'اكتب العدد'); v := round(hospital.num(p->>'price', 0, 9999999, 'اكتب السعر. خدمة بلا سعر لا تُسجَّل'), 2);
    perform hospital.pick(p->>'bearer', case when y.payer = 'cash' then array['coverage', 'patient'] else array['coverage', 'patient', 'payer'] end, 'اختر من يتحمله'); perform hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإضافة');
    insert into case_file.lines(branch_id, account_id, source, grp, name, qty, unit_price, amount, bearer, state, at, by_id, reason) values (p_branch, a.id, 'manual', p->>'grp', t, q, v, round(q * v, 2), p->>'bearer', 'waiting', now(), me, btrim(p->>'reason')) returning * into l;
    perform case_file.log(a, me, 'manual', null, jsonb_build_object('name', t, 'amount', l.amount), l.reason);
  elsif p_action in ('correct', 'bearer') then
    select * into l from case_file.lines where id::text = p->>'line' and account_id = a.id for update;
    if not found then raise exception 'البند غير موجود'; end if;
    if l.reversed or l.reverses is not null or l.corrects is not null or l.state <> 'on' then raise exception 'هذا البند لا يُعدَّل'; end if;
    t := hospital.need(p->>'reason', 3, 500, 'اكتب السبب');
    if p_action = 'bearer' then
      if y.payer = 'cash' then raise exception 'المريض نقدي: كل البنود عليه'; end if;
      perform hospital.pick(p->>'bearer', array['coverage', 'patient', 'payer'], 'اختر من يتحمله'); if l.bearer = p->>'bearer' then raise exception 'لم يتغيّر شيء'; end if;
      update case_file.lines set bearer = p->>'bearer' where id = l.id or corrects = l.id;
      perform case_file.log(a, me, 'bearer', jsonb_build_object('name', l.name, 'bearer', l.bearer), jsonb_build_object('name', l.name, 'bearer', p->>'bearer'), t);
    else                                                                     -- the right amount is typed; the new line is the difference
      v := round(hospital.num(p->>'amount', 0, 99999999, 'اكتب المبلغ الصحيح'), 2);
      if exists (select 1 from case_file.lines where corrects = l.id and state = 'waiting') then raise exception 'يوجد تصحيح ينتظر الاعتماد'; end if;
      select coalesce(l.amount, 0) + coalesce(sum(amount), 0) into q from case_file.lines where corrects = l.id and state = 'on';
      if v = q and (l.amount is not null or exists (select 1 from case_file.lines where corrects = l.id and state = 'on')) then raise exception 'لم يتغيّر شيء'; end if;
      insert into case_file.lines(branch_id, account_id, source, grp, name, qty, unit_price, amount, class_id, bearer, state, corrects, at, by_id, reason) values (p_branch, a.id, 'manual', l.grp, 'تصحيح: ' || left(l.name, 180), 1, v - q, v - q, l.class_id, l.bearer, 'waiting', l.id, now(), me, t);
      perform case_file.log(a, me, 'correct', jsonb_build_object('name', l.name, 'amount', case when l.amount is null and q = 0 then null else q end), jsonb_build_object('name', l.name, 'amount', v), t);
    end if;
  elsif p_action = 'decide' then
    select * into l from case_file.lines where id::text = p->>'line' and account_id = a.id for update;
    if not found or l.state <> 'waiting' then raise exception 'البند لا ينتظر الاعتماد'; end if;
    if l.by_id = me then raise exception 'يعتمد البند شخص آخر غير من سجّله' using errcode = '42501'; end if;
    if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر الاعتماد أو الرفض'; end if;
    if (p->>'ok')::boolean then t := left(btrim(coalesce(p->>'note', '')), 500); else t := hospital.need(p->>'note', 3, 500, 'اكتب سبب الرفض'); end if;
    update case_file.lines set state = case when (p->>'ok')::boolean then 'on' else 'refused' end, decided_by = me, decided_at = now(), decide_note = t where id = l.id;
    perform case_file.log(a, me, case when (p->>'ok')::boolean then 'approved' else 'refused' end, null, jsonb_build_object('name', l.name, 'amount', l.amount), t);

  elsif p_action = 'ask' then                                                -- payments: a record only, nothing is posted anywhere
    v := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب المبلغ المطلوب'), 2); perform hospital.pick(p->>'told', array['patient', 'companion', 'entity'], 'اختر من أُبلغ');
    if exists (select 1 from case_file.payments where account_id = a.id and state = 'waiting') then raise exception 'يوجد طلب دفعة ينتظر الخزنة'; end if;
    insert into case_file.payments(branch_id, account_id, amount, told, note, asked_by) values (p_branch, a.id, v, p->>'told', left(btrim(coalesce(p->>'note', '')), 500), me);
    perform case_file.log(a, me, 'ask', null, jsonb_build_object('amount', v, 'told', p->>'told'), p->>'note');
  elsif p_action in ('ask_cancel', 'receive', 'void') then
    select * into z from case_file.payments where id::text = p->>'payment' and account_id = a.id for update; if not found then raise exception 'الدفعة غير موجودة'; end if;
    if z.state <> (case p_action when 'void' then 'paid' else 'waiting' end) then raise exception '%', case when z.state = 'paid' then 'سُجِّل إيصال هذه الدفعة من قبل' when z.state = 'cancelled' then 'الدفعة ملغاة' else 'الدفعة لم تُحصَّل بعد' end; end if;
    if p_action = 'receive' then
      v := round(hospital.num(p->>'received', 0.01, 99999999, 'اكتب المبلغ المستلم'), 2); perform hospital.pick(p->>'method', array['cash', 'card', 'transfer'], 'اختر طريقة الدفع'); t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم الإيصال');
      if exists (select 1 from case_file.payments where branch_id = p_branch and receipt_no = t and state = 'paid') then raise exception 'رقم الإيصال مسجل من قبل'; end if;
      update case_file.payments set state = 'paid', received = v, method = p->>'method', receipt_no = t, received_by = me, received_at = now() where id = z.id;
      perform case_file.log(a, me, 'receive', null, jsonb_build_object('amount', v, 'receipt', t, 'method', p->>'method'));
    else
      t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإلغاء');
      update case_file.payments set state = 'cancelled', cancelled_by = me, cancelled_at = now(), cancel_reason = t where id = z.id;
      perform case_file.log(a, me, p_action, jsonb_build_object('amount', coalesce(z.received, z.amount), 'receipt', z.receipt_no), null, t);
    end if;

  elsif p_action = 'review' then
    perform hospital.pick(p->>'action', array['ok', 'extend', 'payment', 'doctor'], 'اختر الإجراء');
    if p->>'action' = 'extend' and y.payer = 'cash' then raise exception 'المريض نقدي: لا توجد موافقة تُمدَّد'; end if;
    if coalesce(p->>'told', '') <> '' then
      perform hospital.pick(p->>'told', array['patient', 'companion', 'entity'], 'اختر من أُبلغ'); if coalesce(p->>'told_at', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' then raise exception 'اكتب وقت الإبلاغ مثل 09:15'; end if;
      f := inpatient.at(hospital.day(now()) || 'T' || (p->>'told_at')); if f > now() + interval '10 minutes' then raise exception 'وقت الإبلاغ لم يأت بعد'; end if;
    elsif p->>'action' in ('extend', 'payment') then raise exception 'اختر من أُبلغ'; end if;
    insert into case_file.reviews(branch_id, account_id, day, action, told, told_at, note, by_id) values (p_branch, a.id, hospital.day(now()), p->>'action', nullif(p->>'told', ''), f, left(btrim(coalesce(p->>'note', '')), 500), me);
    perform case_file.log(a, me, 'review', null, jsonb_build_object('action', p->>'action', 'told', nullif(p->>'told', '')), p->>'note');
  else raise exception 'إجراء غير معروف';
  end if;
  b := case_file.board(p_branch);
  if (b #>> '{can,accounts}')::boolean then select * into a from case_file.accounts where id = a.id; b := b || jsonb_build_object('file', case_file.one(a)); end if;
  return b;
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on function case_file.keep() from public, anon, authenticated;
revoke all on function case_file.log(case_file.accounts, uuid, text, jsonb, jsonb, text) from public, anon, authenticated;
revoke all on function case_file.from_days(case_file.accounts) from public, anon, authenticated;
revoke all on function case_file.from_companion(case_file.accounts) from public, anon, authenticated;
revoke all on function case_file.from_charges(case_file.accounts, text) from public, anon, authenticated;
revoke all on function case_file.from_orders(case_file.accounts, text) from public, anon, authenticated;
revoke all on function case_file.from_source(case_file.accounts, text) from public, anon, authenticated;
revoke all on function case_file.withdraw(case_file.accounts, bigint, uuid, text) from public, anon, authenticated;
revoke all on function case_file.sync(uuid) from public, anon, authenticated;
revoke all on function case_file.sync_branch(uuid) from public, anon, authenticated;
revoke all on function case_file.operation_line(uuid, text, text, text, numeric, numeric, timestamptz, uuid, text) from public, anon, authenticated;
revoke all on function case_file.parts(case_file.accounts) from public, anon, authenticated;
revoke all on function case_file.sums(case_file.accounts) from public, anon, authenticated;
revoke all on function case_file.file_row(case_file.accounts) from public, anon, authenticated;
revoke all on function case_file.pay_row(case_file.payments) from public, anon, authenticated;
revoke all on function case_file.board(uuid) from public, anon, authenticated;
revoke all on function case_file.one(case_file.accounts) from public, anon, authenticated;
revoke all on function public.case_file(uuid) from public, anon;
revoke all on function public.case_file_one(uuid, uuid) from public, anon;
revoke all on function public.case_file_act(uuid, text, jsonb) from public, anon;
grant execute on function public.case_file(uuid), public.case_file_one(uuid, uuid), public.case_file_act(uuid, text, jsonb) to authenticated;
-- grant-decision: case_file.keep
-- grant-decision: case_file.log
-- grant-decision: case_file.from_days
-- grant-decision: case_file.from_companion
-- grant-decision: case_file.from_charges
-- grant-decision: case_file.from_orders
-- grant-decision: case_file.from_source
-- grant-decision: case_file.withdraw
-- grant-decision: case_file.sync
-- grant-decision: case_file.sync_branch
-- grant-decision: case_file.operation_line
-- grant-decision: case_file.parts
-- grant-decision: case_file.sums
-- grant-decision: case_file.file_row
-- grant-decision: case_file.pay_row
-- grant-decision: case_file.board
-- grant-decision: case_file.one
-- grant-decision: public.case_file
-- grant-decision: public.case_file_one
-- grant-decision: public.case_file_act

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
insert into dry(step, ok, actual) select 'nothing outside the module changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'case_file') and n.nspname !~ '^pg_' and p.proname not like 'case\_file%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'case_file') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'case_file'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
insert into dry(step, ok, actual) select 'every table: row security, the wall, no client right, a branch', bool_and(c.relrowsecurity and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')
    and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'branch_id' and a.attnotnull)
    and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') and not has_table_privilege('anon', c.oid, 'select,insert,update,delete')), count(*)::text from pg_class c where c.relnamespace = 'case_file'::regnamespace and c.relkind = 'r';
insert into dry(step, ok, actual) select 'inside functions closed to clients, the doors closed to visitors', bool_and((has_function_privilege('authenticated', p.oid, 'execute') = (n.nspname = 'public')) and not has_function_privilege('anon', p.oid, 'execute')), count(*)::text
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'case_file' or p.proname like 'case\_file%';
insert into dry(step, ok, actual) select 'every branch is switched off', not bool_or(case_on), count(*)::text from case_file.branches;
create temp table tp(n int primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
insert into tp(n) select generate_series(1, 5);
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'cf-' || n || left(u::text, 8) || '@invalid.test', now(), now() from tp;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || n, 'cf-' || n || left(u::text, 8) || '@invalid.test', 'reception', true from tp;
insert into public.admin_branches(admin_id, branch_id) select a, 'b0000000-0000-4000-8000-000000000002' from tp where n <> 5 on conflict do nothing;   -- 5 stays a clinic account
create function pg_temp.me(p int) returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub', coalesce((select u from tp where n = p)::text, ''), true), set_config('request.jwt.claims', coalesce(jsonb_build_object('sub', (select u from tp where n = p), 'role', 'authenticated')::text, ''), true), set_config('ssmpd.ro', '', true); end $$;
create function pg_temp.duty(p int, d text) returns void language sql as $$ insert into hospital.assignments(branch_id, duty, admin_id, given_by) select 'b0000000-0000-4000-8000-000000000002', d, a, a from tp where n = p $$;
-- runs a call that must be refused; '' = refused as it should be
create function pg_temp.refused(p_sql text, p_state text default '42501') returns text language plpgsql as $$ begin execute p_sql; return 'accepted'; exception when others then return case when sqlstate = p_state then '' else sqlstate || ' ' || sqlerrm end; end $$;
do $$
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; sw constant uuid := '00000000-0000-4000-8000-000000000002'; r jsonb; m text := ''; i int; p uuid; bed int; v_stay uuid; acc uuid; c1 int; l bigint; pay uuid; charges bigint; orders bigint; t numeric;
begin
  for i in 1..5 loop perform pg_temp.me(i); m := m || pg_temp.refused(format('select public.case_file(%L)', z)) || (select case when public.case_file_home() = '[]' then '' else 'home' end); end loop;
  insert into dry(step, ok, actual) values ('off: refused for everyone, and nothing to show', m = '', m);
  -- an invented patient on an invented bed since the day before yesterday. Nobody is signed in while he is added: a trigger gives a patient the branch of the person who adds him
  perform set_config('request.jwt.claim.sub', '', true), set_config('request.jwt.claims', '', true), set_config('ssmpd.ro', '', true);
  insert into public.patients(full_name, phone, age, branch_id) values ('مريض تجربة ملف الحالة', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, z) returning id into p;
  insert into inpatient.beds(branch_id, unit_id, name, sort) select z, id, 'سرير تجربة ملف الحالة', 999 from inpatient.units where branch_id = z and code = 'emergency' returning id into bed;
  insert into inpatient.stays(branch_id, patient_id, kind, started_at, expected_end, doctor, source, payer, order_reviewed, is_test, created_by) values (z, p, 'stay', now() - interval '50 hours', now() + interval '1 day', 'د. تجربة', 'direct', 'insurance', true, true, (select a from tp where n = 1)) returning id into v_stay;
  insert into inpatient.stay_beds(branch_id, stay_id, bed_id, started_at, created_by) values (z, v_stay, bed, now() - interval '50 hours', (select a from tp where n = 1));
  insert into case_file.classes(branch_id, name) values (z, 'درجة تجربة ملف الحالة') returning id into c1;
  insert into case_file.prices(branch_id, class_id, kind, price, by_id, at) values (z, c1, 'stay', 100, (select a from tp where n = 1), now() - interval '60 hours');
  insert into case_file.placed(branch_id, bed_id, class_id, by_id) values (z, bed, c1, (select a from tp where n = 1));
  update case_file.branches set case_on = true where branch_id = z; select count(*) into charges from hospital.charges; select count(*) into orders from lab_rad.orders;
  perform pg_temp.duty(1, 'patient_accounts'), pg_temp.duty(2, 'patient_accounts'), pg_temp.duty(3, 'hospital_cash');
  perform pg_temp.me(1); r := public.case_file(z); acc := (select x->>'id' from jsonb_array_elements(r->'files') x where x->>'stay_id' = v_stay::text)::uuid;
  insert into dry(step, ok, actual) values ('one account for the stay', acc is not null and (select count(*) from case_file.accounts where stay_id = v_stay) = 1, null);
  r := public.case_file_one(z, acc); t := (r #>> '{sums,total}')::numeric;
  insert into dry(step, ok, actual) values ('its days are counted with the class''s price: 50 hours = 2 or 3 days, by the hour of the trial', (r #>> '{sums,days}')::int in (2, 3) and t = 100 * (r #>> '{sums,days}')::int, r->>'sums');
  r := public.case_file_one(z, acc); insert into dry(step, ok, actual) values ('reading it again adds nothing', (r #>> '{sums,total}')::numeric = t and jsonb_array_length(r->'lines') = t / 100, null);
  r := public.case_file_act(z, 'terms', jsonb_build_object('account', acc, 'share', '90', 'amount', t::text, 'days', ''))->'file';
  insert into dry(step, ok, actual) values ('the split and the alert at 80%', (r #>> '{sums,payer}')::numeric = t * 0.9 and (r #>> '{sums,patient}')::numeric = t * 0.1 and (r #>> '{sums,alert}')::boolean, r #>> '{sums,used}');
  r := public.case_file_act(z, 'manual', jsonb_build_object('account', acc, 'name', 'خدمة تجربة', 'grp', 'medical', 'qty', '1', 'price', '50', 'bearer', 'patient', 'reason', 'تجربة'))->'file'; l := (select id from case_file.lines where account_id = acc and source = 'manual');
  insert into dry(step, ok, actual) values ('a line by hand waits', (r #>> '{sums,total}')::numeric = t, null);
  insert into dry(step, ok, actual) select 'the person who recorded it cannot approve it', q = '', q from pg_temp.refused(format('select public.case_file_act(%L, ''decide'', %L)', z, jsonb_build_object('account', acc, 'line', l, 'ok', true))) q;
  perform pg_temp.me(2); r := public.case_file_act(z, 'decide', jsonb_build_object('account', acc, 'line', l, 'ok', true))->'file'; insert into dry(step, ok, actual) values ('a second person approves it, and it counts', (r #>> '{sums,total}')::numeric = t + 50, null);
  insert into dry(step, ok, actual) select 'a line cannot be deleted', q = '', q from pg_temp.refused(format('delete from case_file.lines where id = %s', l), 'P0001') q;
  r := public.case_file_act(z, 'ask', jsonb_build_object('account', acc, 'amount', '80', 'told', 'patient'))->'file'; pay := (r #>> '{payments,0,id}')::uuid;
  insert into dry(step, ok, actual) select 'patient accounts do not record a receipt', q = '', q from pg_temp.refused(format('select public.case_file_act(%L, ''receive'', ''{}'')', z)) q;
  perform pg_temp.me(3); r := public.case_file_act(z, 'receive', jsonb_build_object('account', acc, 'payment', pay, 'received', '80', 'method', 'cash', 'receipt', 'تجربة ' || left(pay::text, 8)));
  insert into dry(step, ok, actual) values ('the cash duty records the receipt and sees no file', not r ? 'files' and not r ? 'file' and (select state from case_file.payments where id = pay) = 'paid', null);
  insert into dry(step, ok, actual) select 'the cash duty opens no account', q = '', q from pg_temp.refused(format('select public.case_file_one(%L, %L)', z, acc)) q;
  insert into dry(step, ok, actual) values ('the hospital services and the laboratory did not change', charges = (select count(*) from hospital.charges) and orders = (select count(*) from lab_rad.orders), null);
  perform pg_temp.me(4); insert into dry(step, ok, actual) select 'without a duty: refused', q = '', q from pg_temp.refused(format('select public.case_file(%L)', z)) q;
  perform pg_temp.me(5); insert into dry(step, ok, actual) select 'a clinic account is refused', q = '', q from pg_temp.refused(format('select public.case_file(%L)', z)) q;
  perform pg_temp.me(1); insert into dry(step, ok, actual) select 'the clinics have nothing', q = '', q from pg_temp.refused(format('select public.case_file(%L)', sw)) q;
  insert into dry(step, ok, actual) select 'the setup is the super admin''s only', q = '', q from pg_temp.refused(format('select public.case_file_setup(%L)', z)) q;
end $$;
-- the way back
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from case_file.accounts where not is_test) then raise exception 'فيه حسابات حقيقية: احفظها الأول'; end if; end $$;
drop function public.case_file(uuid), public.case_file_one(uuid, uuid), public.case_file_act(uuid, text, jsonb);
drop function case_file.board(uuid), case_file.one(case_file.accounts), case_file.pay_row(case_file.payments), case_file.file_row(case_file.accounts), case_file.sums(case_file.accounts), case_file.parts(case_file.accounts),
  case_file.operation_line(uuid, text, text, text, numeric, numeric, timestamptz, uuid, text), case_file.sync_branch(uuid), case_file.sync(uuid), case_file.withdraw(case_file.accounts, bigint, uuid, text), case_file.from_source(case_file.accounts, text),
  case_file.from_orders(case_file.accounts, text), case_file.from_charges(case_file.accounts, text), case_file.from_companion(case_file.accounts), case_file.from_days(case_file.accounts), case_file.log(case_file.accounts, uuid, text, jsonb, jsonb, text);
drop type case_file.src;
drop table case_file.audit, case_file.reviews, case_file.payments, case_file.lines, case_file.companions, case_file.accounts;
drop function case_file.keep();
notify pgrst, 'reload schema';
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if to_regclass('case_file.accounts') is not null then raise exception 'ارجع عن 20261231110000 الأول'; end if; end $$;
drop function public.case_file_home(), public.case_file_setup(uuid), public.case_file_setup_act(uuid, text, jsonb);
drop schema case_file cascade;
delete from hospital.assignments where duty in ('patient_accounts', 'hospital_cash');
delete from hospital.duties where code in ('patient_accounts', 'hospital_cash');
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry(step, ok, actual) select 'after the way back nothing else changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'case_file') and n.nspname !~ '^pg_' and p.proname not like 'case\_file%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'case_file') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'case_file'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
select n, step "check", ok, actual detail from dry order by ok nulls first, n;
rollback;
