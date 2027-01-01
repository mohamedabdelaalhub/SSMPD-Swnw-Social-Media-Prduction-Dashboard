-- A hospital's kitchen (request 91) and the sale prices of hotel services (91p), pictures approved 2026-12-29: diets per room, the order of each meal, delivery, extra orders of patients
-- and companions, food safety; and price lists with versions that a second person approves. Stands on 20261230100000 (the base) and 20261230200000 (rooms, charges, stores).
-- OFF: two service rows are added, no branch has them switched on. ONLY NEW OBJECTS; the existing price lists and stores do not change.
--   The diet is written by the doctor on duty: that IS the approval the kitchen waits for. No diet of his = the meal is held, not prepared and not delivered. A changed diet = the meal is
--   not delivered before its order is refreshed. The supervising consultant's confirmation (another person) is recorded and holds nothing.
--   An extra order of a patient is compared with his diet, on the server: an item that is not marked for the diet, a patient without a diet and a patient who fasts wait for the doctor.
--   Money: an order says «now» or «on the bill», unless accounts marked the item «part of the service». hospital.charges keeps the line; a payment is only the number of its receipt, taken by the secretary,
--     and then her mark that she handed the money to the safe, to whom and when.
--     Nothing is posted: OPEN STEPS charge_post (the inpatient bill) and cash_post (the cash desk). No price is written here: a price comes from the approved list only.
--   The hotel store is only read, for the cost. Nothing is taken from it: OPEN STEP hotel_stock.
--   Meal times start as 08:00, 15:00 and 20:00, a setting. The minutes until late, the highest fridge temperature and the hours a sample is kept have no value until somebody sets them.
-- Rollback: supabase/rollbacks/20261230220000_hospital_kitchen.rollback.sql · PGlite: tests/hospital-kitchen-sql.cjs · Live dry-run: tests/hospital-kitchen-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('hospital.diet_orders') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('hospital.charges') is null or not exists (select 1 from pg_proc where pronamespace = 'public'::regnamespace and proname = 'inventory_location_cost') then raise exception 'طبّق 20261230200000 الأول'; end if;
end $$;

insert into hospital.services(code, name, sort) values ('kitchen', 'المطبخ والتغذية', 91), ('prices', 'أسعار خدمات الفندقة', 92);
insert into hospital.duties(code, name, services, sort) values ('kitchen_staff', 'المطبخ', '{kitchen}', 9101), ('duty_doctor', 'الطبيب النوباتجي', '{kitchen}', 9102), ('diet_consultant', 'الاستشاري المشرف', '{kitchen}', 9103),
  ('secretary', 'السكرتيرة: تحصيل مبالغ الغرف', '{kitchen}', 9104), ('price_approver', 'معتمد أسعار الفندقة', '{prices}', 9201);
update hospital.duties set services = services || '{kitchen,prices}' where code = 'hotel_accounts';
insert into hospital.setting_keys(key, service, label, kind, unit, lo, hi, start, sort, note) values
  ('kitchen_meal_times', 'kitchen', 'مواعيد الوجبات', 'times', '', null, null, '["08:00", "15:00", "20:00"]', 9101, 'ثلاثة مواعيد: الفطور والغداء والعشاء'),
  ('kitchen_late_minutes', 'kitchen', 'تُعد الوجبة متأخرة بعد موعدها', 'int', 'دقيقة', 1, 300, null, 9102, ''),
  ('kitchen_fridge_max', 'kitchen', 'أعلى حرارة للثلاجة', 'int', 'درجة', 0, 30, null, 9103, ''),
  ('kitchen_sample_hours', 'kitchen', 'مدة حفظ عينة الطعام', 'int', 'ساعة', 1, 720, null, 9104, '');

-- ───────────────────────── hotel items and their prices ─────────────────────────
create table hospital.hotel_items (
  id integer generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id), name text not null check (length(btrim(name)) between 2 and 120),
  kind text not null check (kind in ('drink', 'food', 'meal')), unit text not null check (length(btrim(unit)) between 1 and 30),
  diets text[] not null default '{}' check (diets <@ array['normal', 'diabetic', 'low_salt', 'liquids', 'vegetarian']),   -- the diets it suits. None = every order of a patient waits for the doctor
  included boolean not null default false,                                     -- accounts: part of the service, never charged
  stock_item_id uuid references public.inventory_items(id), unique (branch_id, name), unique (id, branch_id)
);
create table hospital.hotel_lists (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), version integer not null, state text not null default 'draft' check (state in ('draft', 'review', 'approved', 'rejected')),
  valid_from date, made_by uuid not null references public.admins(id), made_at timestamptz not null default now(), approval_id uuid, decided_at timestamptz, decision_note text not null default '',
  unique (branch_id, version), unique (id, branch_id), foreign key (approval_id, branch_id) references hospital.approvals(id, branch_id), check (state in ('draft', 'rejected') or (valid_from is not null and approval_id is not null))
);
create unique index hotel_lists_one_open on hospital.hotel_lists(branch_id) where state in ('draft', 'review');
create table hospital.hotel_prices (
  branch_id uuid not null, list_id uuid not null, item_id integer not null, price numeric(12,2) check (price >= 0), primary key (list_id, item_id),
  foreign key (list_id, branch_id) references hospital.hotel_lists(id, branch_id) on delete cascade, foreign key (item_id, branch_id) references hospital.hotel_items(id, branch_id)
);
-- a list that was sent is never changed, whoever writes
create function hospital.hotel_price_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from hospital.hotel_lists where id = coalesce(new.list_id, old.list_id) and state <> 'draft') then raise exception 'القائمة أُرسلت. لا يتغير سعرها'; end if;
  return coalesce(new, old);
end $$;
create trigger hotel_price_guard before insert or update or delete on hospital.hotel_prices for each row execute function hospital.hotel_price_guard();

-- ───────────────────────── diets, meals, orders, safety ─────────────────────────
create table hospital.diet_orders (                                            -- one row per decision; the last one is the diet
  id bigint generated always as identity primary key, branch_id uuid not null, stay_id uuid not null, diet text not null check (diet in ('normal', 'diabetic', 'low_salt', 'liquids', 'vegetarian')),
  allowed text not null default '', forbidden text not null default '', allergy text not null default '', timing text not null default 'normal' check (timing in ('normal', 'fasting', 'theatre')), fasting_until timestamptz,
  doctor_by uuid not null references public.admins(id), doctor_at timestamptz not null default now(), consultant_by uuid references public.admins(id), consultant_at timestamptz,
  seen_by uuid references public.admins(id), seen_at timestamptz,
  foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id), check ((timing = 'fasting') = (fasting_until is not null)), check (consultant_by is null or consultant_by <> doctor_by)
);
create index diet_orders_stay on hospital.diet_orders(stay_id, id desc);
create table hospital.kitchen_rooms (branch_id uuid not null, stay_id uuid primary key, companion_meals integer not null default 0 check (companion_meals between 0 and 10), note text not null default '' check (length(note) <= 500), foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id));
create table hospital.meal_sheets (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), day date not null, meal text not null check (meal in ('breakfast', 'lunch', 'dinner')),
  doctors integer not null default 0 check (doctors between 0 and 99), approved_by uuid not null references public.admins(id), approved_at timestamptz not null default now(), is_test boolean not null, unique (branch_id, day, meal), unique (id, branch_id)
);
create table hospital.meal_lines (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, sheet_id uuid not null, kind text not null check (kind in ('patient', 'companion', 'doctors')), stay_id uuid, place text not null default '', diet text, qty integer not null check (qty between 1 and 99),
  state text not null default 'waiting' check (state in ('waiting', 'delivered', 'postponed')), reason text check (reason in ('doctor', 'fasting', 'theatre', 'other')), note text not null default '' check (length(note) <= 500),
  delivered_at timestamptz, delivered_by uuid references public.admins(id), sort integer not null default 0,
  foreign key (sheet_id, branch_id) references hospital.meal_sheets(id, branch_id), foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id),
  check ((kind = 'doctors') = (stay_id is null)), check ((state = 'delivered') = (delivered_at is not null)), check (state <> 'postponed' or reason is not null)
);
create unique index meal_lines_once on hospital.meal_lines(sheet_id, kind, coalesce(stay_id, '00000000-0000-0000-0000-000000000000'));
create table hospital.hotel_orders (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, stay_id uuid not null, place text not null, who text not null check (who in ('patient', 'companion')), item_id integer not null, name text not null, qty integer not null check (qty between 1 and 50),
  unit_price numeric(12,2), payer text not null check (payer in ('now', 'bill', 'service')), diet text, conflict text not null default '',
  state text not null check (state in ('doctor', 'open', 'refused', 'delivered', 'cancelled')), doctor_by uuid references public.admins(id), doctor_at timestamptz, close_note text not null default '',
  delivered_at timestamptz, delivered_by uuid references public.admins(id), is_test boolean not null, created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id), foreign key (item_id, branch_id) references hospital.hotel_items(id, branch_id), check (payer = 'service' or unit_price is not null), check (who = 'patient' or conflict = '')
);
create index hotel_orders_recent on hospital.hotel_orders(branch_id, created_at desc);
create table hospital.fridge_readings (id bigint generated always as identity primary key, branch_id uuid not null, fridge_id integer not null, degrees numeric(4,1) not null, at timestamptz not null default now(), by_id uuid not null references public.admins(id), foreign key (fridge_id, branch_id) references hospital.places(id, branch_id));
create table hospital.food_samples (id bigint generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id), no text not null, meal text not null check (meal in ('breakfast', 'lunch', 'dinner')), at timestamptz not null default now(), by_id uuid not null references public.admins(id), unique (branch_id, no));
create table hospital.kitchen_waste (id bigint generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id), kg numeric(8,3) not null check (kg > 0), reason text not null check (reason in ('leftover', 'expired', 'other')), note text not null default '', at timestamptz not null default now(), by_id uuid not null references public.admins(id), check (reason <> 'other' or length(btrim(note)) >= 3));

alter table hospital.hotel_items enable row level security;
alter table hospital.hotel_lists enable row level security;
alter table hospital.hotel_prices enable row level security;
alter table hospital.diet_orders enable row level security;
alter table hospital.kitchen_rooms enable row level security;
alter table hospital.meal_sheets enable row level security;
alter table hospital.meal_lines enable row level security;
alter table hospital.hotel_orders enable row level security;
alter table hospital.fridge_readings enable row level security;
alter table hospital.food_samples enable row level security;
alter table hospital.kitchen_waste enable row level security;
revoke all on hospital.hotel_items, hospital.hotel_lists, hospital.hotel_prices, hospital.diet_orders, hospital.kitchen_rooms, hospital.meal_sheets, hospital.meal_lines, hospital.hotel_orders, hospital.fridge_readings, hospital.food_samples, hospital.kitchen_waste from public, anon, authenticated;

-- ───────────────────────── prices ─────────────────────────
-- the list of a day: approved, started, the latest version among them
create function hospital.hotel_list(p_branch uuid, p_day date) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select id from hospital.hotel_lists where branch_id = p_branch and state = 'approved' and valid_from <= p_day order by valid_from desc, version desc limit 1 $$;
create function hospital.hotel_cost(p_item integer) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select round(public.inventory_location_cost(s.location_id, i.stock_item_id, null, true), 2) from hospital.hotel_items i join hospital.service_stores s on s.branch_id = i.branch_id and s.service = 'prices' where i.id = p_item and i.stock_item_id is not null $$;
create function hospital.prices_board(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare cur uuid := hospital.hotel_list(p_branch, hospital.day(now())); nxt uuid := (select id from hospital.hotel_lists where branch_id = p_branch and state in ('draft', 'review')); store uuid := (select location_id from hospital.service_stores where branch_id = p_branch and service = 'prices');
begin
  return hospital.common(p_branch, 'prices') || jsonb_build_object(
    'can', jsonb_build_object('edit', hospital.has_duty(p_branch, array['hotel_accounts']), 'approve', hospital.has_duty(p_branch, array['price_approver'])),
    'current', (select jsonb_build_object('version', l.version, 'from', l.valid_from, 'to', (select min(n.valid_from) - 1 from hospital.hotel_lists n where n.branch_id = p_branch and n.state = 'approved' and n.valid_from > l.valid_from), 'made_by', hospital.who(l.made_by)) from hospital.hotel_lists l where l.id = cur),
    'next', (select jsonb_build_object('version', l.version, 'state', l.state, 'from', l.valid_from, 'made_by', hospital.who(l.made_by), 'mine', l.made_by = public.my_admin_id(), 'approval', case when l.approval_id is not null then hospital.approval_json(l.approval_id) end) from hospital.hotel_lists l where l.id = nxt),
    'last_no', (select jsonb_build_object('version', l.version, 'note', l.decision_note, 'at', l.decided_at) from hospital.hotel_lists l where l.branch_id = p_branch and l.state = 'rejected' and l.version = (select max(version) from hospital.hotel_lists where branch_id = p_branch)),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'kind', i.kind, 'unit', i.unit, 'diets', i.diets, 'included', i.included, 'stock_item', i.stock_item_id, 'cost', hospital.hotel_cost(i.id), 'price', a.price, 'in_current', a.item_id is not null, 'new_price', b.price, 'in_next', b.item_id is not null) order by i.id), '[]')
      from hospital.hotel_items i left join hospital.hotel_prices a on a.item_id = i.id and a.list_id = cur left join hospital.hotel_prices b on b.item_id = i.id and b.list_id = nxt where i.branch_id = p_branch),
    'store', store, 'store_name', (select name from public.inventory_locations where id = store),
    'stores', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name) order by l.name), '[]') from public.inventory_locations l where l.branch_id = p_branch and l.active),
    'stock_items', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'name', z.name, 'cost', round(public.inventory_location_cost(store, z.id, null, true), 2)) order by z.name), '[]') from (select distinct i.id, i.name from public.inventory_movements m join public.inventory_items i on i.id = m.item_id where m.location_id = store and i.active) z));
end $$;
create function public.hospital_prices(p_branch uuid, p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform hospital.access(p_branch, 'prices'); return hospital.prices_board(p_branch); end $$;
create function public.hospital_prices_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := hospital.access(p_branch, 'prices', case when p_action = 'decide' then array['price_approver'] else array['hotel_accounts'] end); l hospital.hotel_lists; i hospital.hotel_items; t text; d date; v numeric; was jsonb;
begin
  select * into l from hospital.hotel_lists where branch_id = p_branch and state in ('draft', 'review') for update;
  if p_action in ('item', 'item_remove', 'send', 'drop') and (l.id is null or l.state <> 'draft') then raise exception 'افتح إصدارًا جديدًا أولًا'; end if;

  if p_action = 'draft' then                                                 -- a new version starts from the approved one
    if l.id is not null then raise exception 'يوجد إصدار مفتوح: %', l.version; end if;
    insert into hospital.hotel_lists(branch_id, version, made_by) values (p_branch, (select coalesce(max(version), 0) + 1 from hospital.hotel_lists where branch_id = p_branch), me) returning * into l;
    insert into hospital.hotel_prices(branch_id, list_id, item_id, price) select p_branch, l.id, item_id, price from hospital.hotel_prices
      where list_id = coalesce((select id from hospital.hotel_lists where branch_id = p_branch and version = l.version - 1 and state = 'rejected'), hospital.hotel_list(p_branch, hospital.day(now())));   -- a rejected one is corrected, not typed again
    perform hospital.log(p_branch, 'prices', me, 'draft', l.id::text, null, jsonb_build_object('version', l.version));

  elsif p_action = 'item' then                                               -- a new item, or the price and the marks of one that is there
    t := hospital.need(p->>'name', 2, 120, 'اكتب اسم الصنف'); perform hospital.pick(p->>'kind', array['drink', 'food', 'meal'], 'اختر النوع'); perform hospital.need(p->>'unit', 1, 30, 'اكتب الوحدة');
    v := round(hospital.num(p->>'price', 0, 999999, 'اكتب سعر البيع'), 2);
    if jsonb_typeof(p->'diets') is distinct from 'array' or exists (select 1 from jsonb_array_elements_text(p->'diets') z where z not in ('normal', 'diabetic', 'low_salt', 'liquids', 'vegetarian')) then raise exception 'اختر الأنظمة الغذائية المناسبة'; end if;
    if coalesce(p->>'stock_item', '') <> '' and not exists (select 1 from public.inventory_movements z join hospital.service_stores s on s.location_id = z.location_id and s.branch_id = p_branch and s.service = 'prices' where z.item_id::text = p->>'stock_item') then raise exception 'الصنف غير موجود في مخزن الفندقة'; end if;
    if exists (select 1 from hospital.hotel_items z where z.branch_id = p_branch and z.name = t and z.id::text is distinct from nullif(p->>'id', '')) then raise exception 'يوجد صنف بنفس الاسم'; end if;
    if coalesce(p->>'id', '') = '' then
      insert into hospital.hotel_items(branch_id, name, kind, unit, diets, included, stock_item_id) values (p_branch, t, p->>'kind', btrim(p->>'unit'), array(select jsonb_array_elements_text(p->'diets')), coalesce(p->>'included', '') = 'true', nullif(p->>'stock_item', '')::uuid) returning * into i;
    else
      select * into i from hospital.hotel_items where id::text = p->>'id' and branch_id = p_branch for update;
      if not found then raise exception 'الصنف غير موجود'; end if;
      was := to_jsonb(i) || jsonb_build_object('price', (select price from hospital.hotel_prices where list_id = l.id and item_id = i.id));
      update hospital.hotel_items set name = t, kind = p->>'kind', unit = btrim(p->>'unit'), diets = array(select jsonb_array_elements_text(p->'diets')), included = coalesce(p->>'included', '') = 'true', stock_item_id = nullif(p->>'stock_item', '')::uuid where id = i.id returning * into i;
    end if;
    insert into hospital.hotel_prices(branch_id, list_id, item_id, price) values (p_branch, l.id, i.id, v) on conflict (list_id, item_id) do update set price = excluded.price;
    perform hospital.log(p_branch, 'prices', me, 'item', i.id::text, was, to_jsonb(i) || jsonb_build_object('price', v));

  elsif p_action = 'item_remove' then
    delete from hospital.hotel_prices where list_id = l.id and item_id::text = p->>'id';
    if not found then raise exception 'الصنف غير موجود في المسودة'; end if;
    perform hospital.log(p_branch, 'prices', me, 'item_removed', p->>'id', null, null);

  elsif p_action = 'send' then
    if not exists (select 1 from hospital.hotel_prices where list_id = l.id) then raise exception 'أضف صنفًا واحدًا على الأقل'; end if;
    if coalesce(p->>'from', '') !~ '^20\d{2}-\d{2}-\d{2}$' then raise exception 'اكتب تاريخ السريان'; end if;
    d := (p->>'from')::date; if d < hospital.day(now()) then raise exception 'تاريخ السريان لا يكون في الماضي'; end if;
    update hospital.hotel_lists set state = 'review', valid_from = d, made_by = me, approval_id = hospital.approval_open(p_branch, 'prices', l.id::text, array['price_approver'], me) where id = l.id;
    perform hospital.notify(p_branch, 'prices', 'price_approver', 'أسعار خدمات الفندقة', 'إصدار ' || l.version || ' بانتظار المراجعة');
    perform hospital.log(p_branch, 'prices', me, 'sent', l.id::text, null, jsonb_build_object('from', d));

  elsif p_action = 'drop' then
    delete from hospital.hotel_prices where list_id = l.id; delete from hospital.hotel_lists where id = l.id;
    perform hospital.log(p_branch, 'prices', me, 'dropped', l.id::text, to_jsonb(l), null);

  elsif p_action = 'decide' then                                             -- another person, always with a reason
    if l.id is null or l.state <> 'review' then raise exception 'لا يوجد إصدار قيد المراجعة'; end if;
    if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر القرار'; end if;
    t := hospital.need(p->>'note', 3, 500, 'اكتب سبب القرار');
    if (p->>'ok')::boolean and l.valid_from < hospital.day(now()) then d := hospital.day(now()); else d := l.valid_from; end if;            -- approved late: it starts today, never in the past
    perform hospital.approval_sign(p_branch, l.approval_id, 'price_approver', (p->>'ok')::boolean, t, me);
    update hospital.hotel_lists set state = case when (p->>'ok')::boolean then 'approved' else 'rejected' end, valid_from = d, decided_at = now(), decision_note = t where id = l.id;
    perform hospital.log(p_branch, 'prices', me, case when (p->>'ok')::boolean then 'approved' else 'rejected' end, l.id::text, null, jsonb_build_object('version', l.version, 'from', d), t);

  elsif p_action = 'store' then
    if not exists (select 1 from public.inventory_locations z where z.id::text = p->>'store' and z.branch_id = p_branch and z.active) then raise exception 'اختر مخزنًا من مخازن المستشفى'; end if;
    insert into hospital.service_stores(branch_id, service, location_id) values (p_branch, 'prices', (p->>'store')::uuid) on conflict (branch_id, service) do update set location_id = excluded.location_id;
    perform hospital.log(p_branch, 'prices', me, 'store', p_branch::text, null, p->'store');
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital.prices_board(p_branch);
end $$;

-- ───────────────────────── kitchen: reading ─────────────────────────
create function hospital.diet_now(p_stay uuid) returns hospital.diet_orders language sql stable security definer set search_path = pg_catalog, public as $$ select * from hospital.diet_orders where stay_id = p_stay order by id desc limit 1 $$;
-- the time a meal is served today (null = nobody set the three times), and whether a line is late
create function hospital.meal_at(p_branch uuid, p_day date, p_meal text) returns timestamptz language sql stable security definer set search_path = pg_catalog, public as $$
  select case when jsonb_array_length(t) = 3 then (p_day::text || ' ' || (t->>(array_position(array['breakfast', 'lunch', 'dinner'], p_meal) - 1)))::timestamp at time zone 'Africa/Cairo' end from (select hospital.setting(p_branch, 'kitchen_meal_times') t) q $$;
create function hospital.meal_late(p_branch uuid, p_day date, p_meal text, p_state text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(p_state = 'waiting' and now() > hospital.meal_at(p_branch, p_day, p_meal) + make_interval(mins => hospital.setting_int(p_branch, 'kitchen_late_minutes')), false) $$;
-- why an order of a patient must wait for the doctor ('' = it does not)
create function hospital.order_conflict(p_stay uuid, p_item integer) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select case when o.id is null then 'لم يُحدد النظام الغذائي' when o.timing = 'fasting' and o.fasting_until > now() then 'المريض صائم' when o.timing = 'theatre' then 'المريض بالعمليات'
      when i.diets = '{}' then 'الصنف غير مصنف غذائيًا' when not o.diet = any(i.diets) then 'مخالف للنظام الغذائي' else '' end from hospital.hotel_items i left join lateral (select * from hospital.diet_now(p_stay)) o on true where i.id = p_item $$;
create function hospital.kitchen_board(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare today date := hospital.day(now()); lst uuid := hospital.hotel_list(p_branch, hospital.day(now()));
begin
  return hospital.common(p_branch, 'kitchen') || jsonb_build_object(
    'can', jsonb_build_object('kitchen', hospital.has_duty(p_branch, array['kitchen_staff']), 'doctor', hospital.has_duty(p_branch, array['duty_doctor']), 'consultant', hospital.has_duty(p_branch, array['diet_consultant']), 'pay', hospital.has_duty(p_branch, array['secretary'])),
    'rooms', (select coalesce(jsonb_agg(jsonb_build_object('stay', s.stay_id, 'patient', s.patient, 'place', s.place, 'doctor', s.doctor, 'companion_meals', coalesce(k.companion_meals, 0), 'note', coalesce(k.note, ''),
        'diet', case when o.id is not null then jsonb_build_object('id', o.id, 'diet', o.diet, 'allowed', o.allowed, 'forbidden', o.forbidden, 'allergy', o.allergy, 'timing', o.timing, 'fasting_until', o.fasting_until, 'doctor', hospital.who(o.doctor_by), 'at', o.doctor_at, 'mine', o.doctor_by = public.my_admin_id(),
          'consultant', hospital.who(o.consultant_by), 'consultant_at', o.consultant_at, 'seen', o.seen_at is not null) end)), '[]')
      from hospital.stays_now(p_branch) s left join hospital.kitchen_rooms k on k.stay_id = s.stay_id left join lateral (select * from hospital.diet_now(s.stay_id)) o on true),
    'meals', (select jsonb_object_agg(m, jsonb_build_object('at', hospital.meal_at(p_branch, today, m), 'sheet', (select jsonb_build_object('id', h.id, 'doctors', h.doctors, 'by', hospital.who(h.approved_by), 'approved_at', h.approved_at) from hospital.meal_sheets h where h.branch_id = p_branch and h.day = today and h.meal = m),
        'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'kind', x.kind, 'stay', x.stay_id, 'place', x.place, 'patient', p.full_name, 'diet', x.diet, 'qty', x.qty, 'state', x.state, 'reason', x.reason, 'note', x.note, 'at', x.delivered_at, 'late', hospital.meal_late(p_branch, today, m, x.state), 'changed', x.kind = 'patient' and x.state <> 'delivered' and (hospital.diet_now(x.stay_id)).diet is distinct from x.diet) order by x.sort, x.kind = 'doctors', x.kind = 'companion'), '[]')
          from hospital.meal_lines x join hospital.meal_sheets h on h.id = x.sheet_id left join inpatient.stays y on y.id = x.stay_id left join public.patients p on p.id = y.patient_id where h.branch_id = p_branch and h.day = today and h.meal = m))) from unnest(array['breakfast', 'lunch', 'dinner']) m),
    'orders', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'who', o.who, 'stay', o.stay_id, 'place', o.place, 'patient', p.full_name, 'name', o.name, 'qty', o.qty, 'price', o.unit_price, 'payer', o.payer, 'diet', o.diet, 'conflict', o.conflict, 'state', o.state, 'at', o.created_at, 'note', o.close_note,
        'doctor', hospital.who(o.doctor_by), 'paid', c.paid_at is not null, 'receipt', c.receipt_no, 'delivered_at', o.delivered_at) order by o.created_at desc), '[]')
      from hospital.hotel_orders o join inpatient.stays y on y.id = o.stay_id join public.patients p on p.id = y.patient_id left join hospital.charges c on c.service = 'kitchen' and c.source = o.id::text
      where o.branch_id = p_branch and (hospital.day(o.created_at) = today or o.state in ('doctor', 'open'))),
    'menu', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'kind', i.kind, 'unit', i.unit, 'diets', i.diets, 'included', i.included, 'price', r.price) order by i.id), '[]') from hospital.hotel_prices r join hospital.hotel_items i on i.id = r.item_id where r.list_id = lst),
    'fridges', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'name', z.name, 'degrees', r.degrees, 'at', r.at) order by z.id), '[]') from hospital.places z left join lateral (select degrees, at from hospital.fridge_readings where fridge_id = z.id and hospital.day(at) = today order by id desc limit 1) r on true where z.branch_id = p_branch and z.kind = 'fridge' and z.active),
    'samples', (select coalesce(jsonb_agg(jsonb_build_object('no', s.no, 'meal', s.meal, 'at', s.at, 'until', s.at + make_interval(hours => hospital.setting_int(p_branch, 'kitchen_sample_hours'))) order by s.id desc), '[]') from (select * from hospital.food_samples where branch_id = p_branch order by id desc limit 12) s),
    'waste', (select coalesce(jsonb_object_agg(q.reason, q.kg), '{}') from (select reason, sum(kg) kg from hospital.kitchen_waste where branch_id = p_branch and hospital.day(at) = today group by reason) q))
  -- the money taken at the rooms: who holds it, and what went to the safe today
  || case when hospital.has_duty(p_branch, array['secretary', 'hotel_accounts']) then jsonb_build_object('cash', jsonb_build_object(
    'waiting', (select coalesce(jsonb_agg(jsonb_build_object('id', c.source, 'name', c.name, 'place', c.place, 'qty', c.qty, 'amount', c.qty * c.unit_price, 'receipt', c.receipt_no, 'at', c.paid_at, 'by', hospital.who(c.paid_by)) order by c.paid_at), '[]') from hospital.charges c where c.branch_id = p_branch and c.service = 'kitchen' and c.paid_at is not null and c.handed_at is null),
    'handed', (select coalesce(jsonb_agg(jsonb_build_object('at', q.handed_at, 'by', hospital.who(q.handed_by), 'to', q.handed_to, 'amount', q.v, 'receipts', q.l) order by q.handed_at desc), '[]') from (select handed_at, handed_by, handed_to, sum(qty * unit_price) v, jsonb_agg(receipt_no order by paid_at) l from hospital.charges where branch_id = p_branch and service = 'kitchen' and hospital.day(handed_at) = today group by 1, 2, 3) q))) else '{}' end;
end $$;
create function public.hospital_kitchen(p_branch uuid, p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform hospital.access(p_branch, 'kitchen'); return hospital.kitchen_board(p_branch); end $$;

-- ───────────────────────── kitchen: writing ─────────────────────────
create function hospital.order_charge(o hospital.hotel_orders, p_me uuid) returns void language sql security definer set search_path = pg_catalog, public as $$
  insert into hospital.charges(branch_id, service, source, item_id, stay_id, patient_id, place, for_companion, name, unit, qty, unit_price, payer, is_test, created_by)
    select o.branch_id, 'kitchen', o.id::text, o.item_id, o.stay_id, y.patient_id, o.place, o.who = 'companion', o.name, i.unit, o.qty, o.unit_price, o.payer, o.is_test, p_me from inpatient.stays y, hospital.hotel_items i where y.id = o.stay_id and i.id = o.item_id $$;
create function public.hospital_kitchen_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; test boolean; s record; o hospital.hotel_orders; d hospital.diet_orders; h hospital.meal_sheets; x hospital.meal_lines; t text; n integer; v numeric; i hospital.hotel_items; f timestamptz; m text;
begin
  me := hospital.access(p_branch, 'kitchen', case when p_action in ('room', 'sheet', 'deliver', 'line', 'basic', 'order', 'order_cancel', 'order_deliver', 'safety') then array['kitchen_staff'] when p_action in ('diet', 'order_doctor') then array['duty_doctor'] when p_action = 'consultant' then array['diet_consultant']
    when p_action in ('pay', 'hand_over') then array['secretary'] else '{}' end);
  select setup_mode into test from hospital.branches where branch_id = p_branch;
  if p_action in ('room', 'diet', 'consultant', 'order', 'basic') then
    select * into s from hospital.stays_now(p_branch) z where z.stay_id::text = p->>'stay';
    if not found then raise exception 'اختر الغرفة'; end if;
  end if;

  if p_action = 'diet' then                                                  -- the doctor on duty: a new decision, the old one stays in the history
    perform hospital.pick(p->>'diet', array['normal', 'diabetic', 'low_salt', 'liquids', 'vegetarian'], 'اختر النظام الغذائي'); perform hospital.pick(p->>'timing', array['normal', 'fasting', 'theatre'], 'اختر المواعيد');
    if p->>'timing' = 'fasting' then
      if coalesce(p->>'until', '') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$' then raise exception 'اكتب موعد انتهاء الصيام'; end if;
      f := (p->>'until')::timestamp at time zone 'Africa/Cairo'; if f <= now() then raise exception 'موعد انتهاء الصيام فات'; end if;
    end if;
    insert into hospital.diet_orders(branch_id, stay_id, diet, allowed, forbidden, allergy, timing, fasting_until, doctor_by) values (p_branch, s.stay_id, p->>'diet', left(btrim(coalesce(p->>'allowed', '')), 500), left(btrim(coalesce(p->>'forbidden', '')), 500), left(btrim(coalesce(p->>'allergy', '')), 500), p->>'timing', f, me) returning * into d;
    perform hospital.notify(p_branch, 'kitchen', 'kitchen_staff', 'تعديل النظام الغذائي', s.place); perform hospital.notify(p_branch, 'kitchen', 'diet_consultant', 'نظام غذائي بانتظار تأكيدك', s.place);
    perform hospital.log(p_branch, 'kitchen', me, 'diet', s.stay_id::text, null, to_jsonb(d));

  elsif p_action = 'consultant' then                                         -- recorded only: the kitchen already works by the diet of the doctor on duty
    d := hospital.diet_now(s.stay_id);
    if d.id is null or d.id::text is distinct from p->>'diet_id' then raise exception 'تغيّر النظام الغذائي. راجعه مرة أخرى'; end if;
    if d.consultant_by is not null then raise exception 'سُجِّل التأكيد من قبل'; end if;
    if d.doctor_by = me then raise exception 'التأكيد من شخص آخر غير من كتب النظام الغذائي' using errcode = '42501'; end if;
    update hospital.diet_orders set consultant_by = me, consultant_at = now() where id = d.id;
    perform hospital.log(p_branch, 'kitchen', me, 'diet_confirmed', s.stay_id::text, null, jsonb_build_object('diet', d.id));

  elsif p_action = 'room' then                                               -- the kitchen read it: its note and the companion's meals
    if coalesce(p->>'companion_meals', '') !~ '^\d{1,2}$' or (p->>'companion_meals')::int > 10 then raise exception 'اكتب عدد وجبات المرافق من 0 إلى 10'; end if;
    insert into hospital.kitchen_rooms(branch_id, stay_id, companion_meals, note) values (p_branch, s.stay_id, (p->>'companion_meals')::int, left(btrim(coalesce(p->>'note', '')), 500)) on conflict (stay_id) do update set companion_meals = excluded.companion_meals, note = excluded.note;
    update hospital.diet_orders set seen_by = me, seen_at = now() where id::text = p->>'diet_id' and stay_id = s.stay_id and seen_at is null;
    perform hospital.log(p_branch, 'kitchen', me, 'room', s.stay_id::text, null, p - 'stay');

  elsif p_action = 'sheet' then                                              -- the order of one meal; pressed again it takes who came in and what changed, and leaves what was delivered
    m := hospital.pick(p->>'meal', array['breakfast', 'lunch', 'dinner'], 'اختر الوجبة');
    if coalesce(p->>'doctors', '') !~ '^\d{1,2}$' then raise exception 'اكتب عدد وجبات الأطباء النوباتجيين'; end if;
    insert into hospital.meal_sheets(branch_id, day, meal, doctors, approved_by, is_test) values (p_branch, hospital.day(now()), m, (p->>'doctors')::int, me, test) on conflict (branch_id, day, meal) do update set doctors = excluded.doctors, approved_by = excluded.approved_by, approved_at = now() returning * into h;
    delete from hospital.meal_lines z where z.sheet_id = h.id and z.state <> 'delivered' and (z.kind <> 'doctors' and not exists (select 1 from hospital.stays_now(p_branch) y where y.stay_id = z.stay_id) or z.kind = 'doctors' and h.doctors = 0 or z.kind = 'companion' and not exists (select 1 from hospital.kitchen_rooms k where k.stay_id = z.stay_id and k.companion_meals > 0));
    n := 0;
    for s in select y.*, coalesce(k.companion_meals, 0) meals, (hospital.diet_now(y.stay_id)).* from hospital.stays_now(p_branch) y left join hospital.kitchen_rooms k on k.stay_id = y.stay_id loop
      n := n + 1; t := case when s.diet is null then 'doctor' when s.timing = 'theatre' then 'theatre' when s.timing = 'fasting' and s.fasting_until > coalesce(hospital.meal_at(p_branch, hospital.day(now()), m), now()) then 'fasting' end;
      insert into hospital.meal_lines(branch_id, sheet_id, kind, stay_id, place, diet, qty, state, reason, sort) values (p_branch, h.id, 'patient', s.stay_id, s.place, s.diet, 1, case when t is null then 'waiting' else 'postponed' end, t, n)
        on conflict (sheet_id, kind, coalesce(stay_id, '00000000-0000-0000-0000-000000000000')) do update set place = excluded.place, diet = excluded.diet, sort = excluded.sort,
          state = case when hospital.meal_lines.note = '' then excluded.state else hospital.meal_lines.state end, reason = case when hospital.meal_lines.note = '' then excluded.reason else hospital.meal_lines.reason end where hospital.meal_lines.state <> 'delivered';   -- a state written by hand with a note stays
      if s.meals > 0 then insert into hospital.meal_lines(branch_id, sheet_id, kind, stay_id, place, qty, sort) values (p_branch, h.id, 'companion', s.stay_id, s.place, s.meals, n)
        on conflict (sheet_id, kind, coalesce(stay_id, '00000000-0000-0000-0000-000000000000')) do update set place = excluded.place, qty = excluded.qty, sort = excluded.sort where hospital.meal_lines.state <> 'delivered'; end if;
    end loop;
    if h.doctors > 0 then insert into hospital.meal_lines(branch_id, sheet_id, kind, place, qty, sort) values (p_branch, h.id, 'doctors', 'الأطباء النوباتجيون', h.doctors, 9999) on conflict (sheet_id, kind, coalesce(stay_id, '00000000-0000-0000-0000-000000000000')) do update set qty = excluded.qty where hospital.meal_lines.state <> 'delivered'; end if;
    perform hospital.log(p_branch, 'kitchen', me, 'sheet', h.id::text, null, jsonb_build_object('meal', m, 'doctors', h.doctors));

  elsif p_action in ('deliver', 'line') then
    select * into x from hospital.meal_lines where id::text = p->>'id' and branch_id = p_branch for update;
    if not found then raise exception 'الوجبة غير موجودة'; end if;
    select * into h from hospital.meal_sheets where id = x.sheet_id;
    if p_action = 'deliver' then
      if x.state = 'delivered' then raise exception 'سُلِّمت الوجبة من قبل'; end if;
      if x.kind = 'patient' then d := hospital.diet_now(x.stay_id); if d.id is null then raise exception 'لم يحدد الطبيب النظام الغذائي لهذا المريض'; end if;
        if d.timing = 'fasting' and d.fasting_until > now() then raise exception 'المريض صائم حتى %', to_char(d.fasting_until at time zone 'Africa/Cairo', 'HH24:MI'); end if;
        if d.diet is distinct from x.diet then raise exception 'تغيّر النظام الغذائي بعد اعتماد الأمر. حدِّث أمر الوجبة أولًا'; end if;
      end if;
      update hospital.meal_lines set state = 'delivered', reason = null, delivered_at = now(), delivered_by = me where id = x.id;
      if x.kind = 'companion' then                                           -- the companion's basic meal is inside his amount: kept as part of the service, without a price
        insert into hospital.charges(branch_id, service, source, stay_id, patient_id, place, for_companion, name, unit, qty, payer, is_test, created_by) select p_branch, 'kitchen', 'meal ' || x.id, x.stay_id, y.patient_id, x.place, true, 'وجبة مرافق أساسية', 'وجبة', x.qty, 'service', h.is_test, me from inpatient.stays y where y.id = x.stay_id
          on conflict (service, source) do update set cancelled_at = null, qty = excluded.qty;
      end if;
    else
      if x.kind = 'patient' and (hospital.diet_now(x.stay_id)).id is null then raise exception 'لا تُجهَّز وجبة المريض قبل اعتماد الطبيب النوباتجي لنظامه الغذائي'; end if;
      perform hospital.pick(p->>'state', array['waiting', 'postponed'], 'اختر الحالة'); t := left(btrim(coalesce(p->>'note', '')), 500);
      if p->>'state' = 'postponed' then perform hospital.pick(p->>'reason', array['fasting', 'theatre', 'other'], 'اختر السبب'); if p->>'reason' = 'other' and length(t) < 3 then raise exception 'اكتب السبب'; end if; end if;
      update hospital.meal_lines set state = p->>'state', reason = case when p->>'state' = 'postponed' then p->>'reason' end, note = t, delivered_at = null, delivered_by = null where id = x.id;
      update hospital.charges set cancelled_at = now() where service = 'kitchen' and source = 'meal ' || x.id and cancelled_at is null;
    end if;
    perform hospital.log(p_branch, 'kitchen', me, p_action, x.id::text, to_jsonb(x), p - 'id');

  elsif p_action = 'basic' then                                              -- a companion's basic meal that was not in the order
    m := hospital.pick(p->>'meal', array['breakfast', 'lunch', 'dinner'], 'اختر الوجبة');
    if coalesce(p->>'qty', '') !~ '^\d{1,2}$' or (p->>'qty')::int not between 1 and 10 then raise exception 'اكتب العدد من 1 إلى 10'; end if;
    select * into h from hospital.meal_sheets where branch_id = p_branch and day = hospital.day(now()) and meal = m;
    if not found then raise exception 'اعتمد أمر الوجبة أولًا'; end if;
    insert into hospital.meal_lines(branch_id, sheet_id, kind, stay_id, place, qty, sort) values (p_branch, h.id, 'companion', s.stay_id, s.place, (p->>'qty')::int, coalesce((select sort from hospital.meal_lines where sheet_id = h.id and stay_id = s.stay_id and kind = 'patient'), 9998))
      on conflict (sheet_id, kind, coalesce(stay_id, '00000000-0000-0000-0000-000000000000')) do update set qty = excluded.qty where hospital.meal_lines.state <> 'delivered';
    if not found then raise exception 'سُلِّمت وجبة المرافق من قبل'; end if;
    perform hospital.log(p_branch, 'kitchen', me, 'basic', h.id::text, null, p);

  elsif p_action = 'order' then
    perform hospital.pick(p->>'who', array['patient', 'companion'], 'اختر: مريض أو مرافق');
    if coalesce(p->>'qty', '') !~ '^\d{1,2}$' or (p->>'qty')::int not between 1 and 50 then raise exception 'اكتب العدد من 1 إلى 50'; end if;
    select z.* into i from hospital.hotel_items z where z.id::text = p->>'item' and z.branch_id = p_branch;
    select r.price into v from hospital.hotel_prices r where r.item_id = i.id and r.list_id = hospital.hotel_list(p_branch, hospital.day(now()));
    if not found then raise exception 'اختر صنفًا من الأسعار المعتمدة'; end if;
    t := case when i.included then 'service' else hospital.pick(p->>'payer', array['now', 'bill'], 'اختر السداد: الآن أو على فاتورة المريض') end;
    d := hospital.diet_now(s.stay_id); m := case when p->>'who' = 'patient' then hospital.order_conflict(s.stay_id, i.id) else '' end;
    insert into hospital.hotel_orders(branch_id, stay_id, place, who, item_id, name, qty, unit_price, payer, diet, conflict, state, is_test, created_by)
      values (p_branch, s.stay_id, s.place, p->>'who', i.id, i.name, (p->>'qty')::int, v, t, case when p->>'who' = 'patient' then d.diet end, m, case when m = '' then 'open' else 'doctor' end, test, me) returning * into o;
    if m = '' then perform hospital.order_charge(o, me); else perform hospital.notify(p_branch, 'kitchen', 'duty_doctor', 'طلب بانتظار موافقة الطبيب', s.place || ' · ' || i.name || ' · ' || m, true); end if;
    perform hospital.log(p_branch, 'kitchen', me, 'ordered', o.id::text, null, to_jsonb(o));

  elsif p_action in ('order_doctor', 'order_cancel', 'order_deliver', 'pay') then
    select * into o from hospital.hotel_orders where id::text = p->>'id' and branch_id = p_branch for update;
    if not found then raise exception 'الطلب غير موجود'; end if;
    if o.state in ('refused', 'delivered', 'cancelled') then raise exception 'الطلب مغلق'; end if;
    if p_action = 'order_doctor' then
      if o.state <> 'doctor' then raise exception 'الطلب لا يحتاج موافقة الطبيب'; end if;
      if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر القرار'; end if;
      t := btrim(coalesce(p->>'note', '')); if not (p->>'ok')::boolean and length(t) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update hospital.hotel_orders set state = case when (p->>'ok')::boolean then 'open' else 'refused' end, doctor_by = me, doctor_at = now(), close_note = left(t, 500) where id = o.id returning * into o;
      if o.state = 'open' then perform hospital.order_charge(o, me); end if;
    elsif p_action = 'order_cancel' then
      t := hospital.need(p->>'note', 3, 500, 'اكتب سبب الرفض');
      if exists (select 1 from hospital.charges c where c.service = 'kitchen' and c.source = o.id::text and c.paid_at is not null) then raise exception 'الطلب مسدد. تراجعه الحسابات أولًا'; end if;
      update hospital.hotel_orders set state = 'cancelled', close_note = t where id = o.id;
      update hospital.charges set cancelled_at = now() where service = 'kitchen' and source = o.id::text;
    elsif o.state = 'doctor' then raise exception 'الطلب بانتظار موافقة الطبيب';
    elsif p_action = 'pay' then                                              -- only the number of the receipt: the cash desk itself is an open step
      if o.payer <> 'now' then raise exception 'الطلب ليس للسداد الآن'; end if;
      t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم الإيصال');
      update hospital.charges set paid_at = now(), paid_by = me, receipt_no = t where service = 'kitchen' and source = o.id::text and paid_at is null;
      if not found then raise exception 'الطلب مسدد من قبل'; end if;
    else
      if o.payer = 'now' and not exists (select 1 from hospital.charges c where c.service = 'kitchen' and c.source = o.id::text and c.paid_at is not null) then raise exception 'سجّل السداد أولًا'; end if;
      if o.who = 'patient' and o.doctor_by is null and hospital.order_conflict(o.stay_id, o.item_id) <> '' then raise exception 'تغيّر النظام الغذائي بعد الطلب. اسأل الطبيب أو سجّل طلبًا جديدًا'; end if;
      update hospital.hotel_orders set state = 'delivered', delivered_at = now(), delivered_by = me where id = o.id;
    end if;
    perform hospital.log(p_branch, 'kitchen', me, p_action, o.id::text, null, p - 'id');

  elsif p_action = 'hand_over' then                                          -- the secretary hands what she took to the safe: exactly the lines she saw, once
    t := hospital.need(p->>'to', 2, 120, 'اكتب اسم مستلم الخزينة');
    if jsonb_typeof(p->'ids') is distinct from 'array' or jsonb_array_length(p->'ids') = 0 then raise exception 'لا توجد مبالغ للتسليم'; end if;
    update hospital.charges set handed_at = now(), handed_by = me, handed_to = t where branch_id = p_branch and service = 'kitchen' and paid_at is not null and handed_at is null and source in (select jsonb_array_elements_text(p->'ids'));
    get diagnostics n = row_count;
    if n <> jsonb_array_length(p->'ids') then raise exception 'تغيّرت القائمة. راجعها مرة أخرى'; end if;
    perform hospital.log(p_branch, 'kitchen', me, 'hand_over', '', null, jsonb_build_object('to', t, 'ids', p->'ids'));

  elsif p_action = 'safety' then                                             -- one part is enough
    n := 0;
    if coalesce(p->>'fridge', '') <> '' or coalesce(p->>'degrees', '') <> '' then
      if not exists (select 1 from hospital.places z where z.id::text = p->>'fridge' and z.branch_id = p_branch and z.kind = 'fridge' and z.active) then raise exception 'اختر الثلاجة'; end if;
      insert into hospital.fridge_readings(branch_id, fridge_id, degrees, by_id) values (p_branch, (p->>'fridge')::int, hospital.degrees(p->>'degrees', 'اكتب درجة الحرارة'), me); n := n + 1;
    end if;
    if coalesce(p->>'sample', '') <> '' then insert into hospital.food_samples(branch_id, no, meal, by_id) values (p_branch, hospital.next_no(p_branch, 'food_sample', '', 3), hospital.pick(p->>'sample', array['breakfast', 'lunch', 'dinner'], 'اختر الوجبة'), me); n := n + 1; end if;
    if coalesce(p->>'kg', '') <> '' then
      perform hospital.pick(p->>'reason', array['leftover', 'expired', 'other'], 'اختر سبب الهالك'); if p->>'reason' = 'other' then perform hospital.need(p->>'note', 3, 300, 'اكتب سبب الهالك'); end if;
      insert into hospital.kitchen_waste(branch_id, kg, reason, note, by_id) values (p_branch, hospital.num(p->>'kg', 0.001, 9999, 'اكتب كمية الهالك'), p->>'reason', left(btrim(coalesce(p->>'note', '')), 300), me); n := n + 1;
    end if;
    if n = 0 then raise exception 'سجّل قسمًا واحدًا على الأقل'; end if;
    perform hospital.log(p_branch, 'kitchen', me, 'safety', '', null, p);
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital.kitchen_board(p_branch);
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on all functions in schema hospital from public, anon, authenticated;
-- grant-decision: hospital.hotel_price_guard
-- grant-decision: hospital.hotel_list
-- grant-decision: hospital.hotel_cost
-- grant-decision: hospital.prices_board
-- grant-decision: hospital.diet_now
-- grant-decision: hospital.meal_at
-- grant-decision: hospital.meal_late
-- grant-decision: hospital.order_conflict
-- grant-decision: hospital.kitchen_board
-- grant-decision: hospital.order_charge
-- grant-decision: public.hospital_prices
-- grant-decision: public.hospital_prices_act
-- grant-decision: public.hospital_kitchen
-- grant-decision: public.hospital_kitchen_act
revoke all on function public.hospital_prices(uuid, jsonb), public.hospital_prices_act(uuid, text, jsonb), public.hospital_kitchen(uuid, jsonb), public.hospital_kitchen_act(uuid, text, jsonb) from public, anon;
grant execute on function public.hospital_prices(uuid, jsonb), public.hospital_prices_act(uuid, text, jsonb), public.hospital_kitchen(uuid, jsonb), public.hospital_kitchen_act(uuid, text, jsonb) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
