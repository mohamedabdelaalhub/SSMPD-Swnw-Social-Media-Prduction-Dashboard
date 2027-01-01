-- The case file and its open account in a hospital, part 1 of 2: the switch, the rules of counting days, room classes and their prices, who does what (owner 2026-12-30). A draft: OFF.
-- ONLY NEW OBJECTS: the private schema «case_file» and three public functions, plus two rows in hospital.duties. No existing table, function, policy or row changes.
--   The switch: case_file.branches.case_on. The first hospital gets a row with case_on = FALSE, so nobody sees anything. A branch without a row has nothing at all.
--   No client function turns it on. To open it for a branch:  update case_file.branches set case_on = true where branch_id = '…';
--   Then only the super admin sees the screens, until he gives the two duties below to people of the branch.
--   Reused from the hospital's base: hospital.duties, hospital.assignments, hospital.has_duty, and the small helpers need / pick / num / day / who. The two duties are not tied to a support
--     service, so the setup screen of the support services does not show them. Settings and notices are NOT reused: both hang on a row in hospital.services, and a new row there would appear
--     in the live setup screen while this module is still off. The rules live in case_file.branches, their history in case_file.setting_history; the alerts are on the module's own screens.
--   Every public function goes through case_file.access() (or setup_access): signed in + the switch + can_see_branch + the branch picked now (patient_branch_ok) + the duty.
--   Days: the hospital day starts at 12:00 noon and the day of leaving counts after 24 hours from the admission: both are settings with these starting values.
--     TWO PARTS OF THE RULE WERE NOT SAID and are settings too: a stay under those hours counts as one day (or none), and the hours before noon on the day of admission belong to the day that starts
--     that noon (or are a day of their own). The screen shows every day with the reason it was counted or not.
--   Prices: every class starts without any price. A day of a class without a price is a line without a price, and it does not count.
-- Rollback: supabase/rollbacks/20261231100000_case_file_base.rollback.sql · PGlite: tests/case-file-sql.cjs · Live dry-run (both parts): tests/case-file-live-rollback.sql
begin;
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
commit;
