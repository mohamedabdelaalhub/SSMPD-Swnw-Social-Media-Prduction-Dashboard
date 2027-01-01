-- Laboratory and radiology, part 5 of 6: the lab's daily control readings and the reagent fridges, the devices' faults, preventive maintenance and calibration, and what each
-- test uses against the count. A draft, OFF like the whole module.
-- NO acceptable limit, period, alert or quantity is written here: they start EMPTY. A limit is never edited: it ends and a new one starts; a reading keeps a copy of the limit it was judged by.
-- A device with an open fault, or whose control reading of today is missing or outside its limits, is refused when a result is entered or an exam starts (lab_rad.device_gate).
--   A device without a registered limit is not judged and not stopped.
-- What a test uses is written beside the order when the sample is drawn, the exam ends or a film is repeated. It moves NOTHING in the stores and no money: it is compared with
--   what really left the chosen stores (public.inventory_movements, read only) and with the last approved count.
-- Rollback: supabase/rollbacks/20261230330000_lab_rad_quality.rollback.sql · PGlite: tests/lab-rad-quality-sql.cjs · Live dry-run (all parts): tests/lab-rad-live-rollback.sql
begin;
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
commit;
