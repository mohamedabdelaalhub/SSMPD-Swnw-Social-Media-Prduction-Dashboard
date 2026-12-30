-- A hospital's cleaning supplies (request 94, pictures approved 2026-12-29): receiving with batch, expiry and the chemical safety certificate, issue to a department or
-- a floor, items drawn for a patient's room, use against the standard. Stands on 20261230100000 (the shared base): its door, duties, settings, pictures, log.
-- OFF: the service row is added, no branch has it switched on. ONLY NEW OBJECTS; nothing existing changes.
--   Stock: the stores are only READ (inventory_location_balance of the store the hospital picks). A receipt or an issue recorded here is a line that waits for its movement
--     in the stores: supply_moves.stored_at stays null until a person says it was entered there. Until then it counts in «المتبقي» here, afterwards the store counts it.
--     OPEN STEP (named) stock_post: the automatic movement in the stores.
--   Money: hospital.charges keeps what may be charged and how accounts decided it (on the bill / part of the service, and «now» for the kitchen). Nothing reaches a bill, an
--     account or a cash desk: posted_at stays null. OPEN STEP (named) charge_post: needs the inpatient bill.
--   A wrong issue to a room is corrected by the head of nursing only, with a reason: the wrong line is cancelled and stays in the log, the right one takes its place.
--   Money taken at a room (the kitchen): handed_* keeps that the secretary handed it to the safe. A mark, not a posting.
--   Prices, minimums, standards and days are settings without values. A person without the accounts duty never receives a price.
-- Rollback: supabase/rollbacks/20261230200000_hospital_cleaning_supplies.rollback.sql · PGlite: tests/hospital-supplies-sql.cjs · Live dry-run: tests/hospital-supplies-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('hospital.supply_items') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('hospital.access(uuid,text,text[])') is null or not exists (select 1 from pg_proc where pronamespace = 'public'::regnamespace and proname = 'inventory_location_balance') then raise exception 'طبّق 20261230100000 الأول'; end if;
end $$;

insert into hospital.services(code, name, sort) values ('supplies', 'مستلزمات النظافة', 94);
insert into hospital.duties(code, name, services, sort) values
  ('supplies_keeper', 'أمين مخزن النظافة', '{supplies}', 9401), ('supplies_supervisor', 'مشرف مستلزمات النظافة', '{supplies}', 9402),
  ('room_worker', 'عامل خدمة الغرف', '{supplies}', 9403), ('hotel_accounts', 'حسابات خدمات الفندقة', '{supplies}', 9404), ('nursing_head', 'رئيس التمريض: تصحيح صرف الغرف', '{supplies}', 9405);
insert into hospital.setting_keys(key, service, label, kind, unit, lo, hi, start, sort) values ('supplies_expiry_days', 'supplies', 'التنبيه قبل انتهاء الصلاحية', 'int', 'يوم', 0, 365, null, 9401);

-- ───────────────────────── what may be charged (cleaning supplies, kitchen) ─────────────────────────
create table hospital.charges (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), service text not null, source text not null, item_id integer,
  stay_id uuid not null, patient_id uuid not null references public.patients(id), place text not null, for_companion boolean not null default false,
  name text not null, unit text not null default '', qty numeric(12,3) not null check (qty > 0),
  unit_price numeric(12,2) check (unit_price >= 0),                            -- null = accounts have not set a price yet
  payer text check (payer in ('now', 'bill', 'service')),                      -- paid at once / on the patient's bill / part of the service; null = accounts have not decided yet
  paid_at timestamptz, paid_by uuid references public.admins(id), receipt_no text not null default '',
  handed_at timestamptz, handed_by uuid references public.admins(id), handed_to text not null default '' check (length(handed_to) <= 120),    -- the money of paid_at went to the safe
  cancelled_at timestamptz, posted_at timestamptz, posted_ref text,            -- posted_*: the open step charge_post. Nothing writes them today
  is_test boolean not null, created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  unique (service, source), foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id),
  check (paid_at is null or (payer = 'now' and paid_by is not null)), check (posted_at is null or cancelled_at is null),
  check ((handed_at is null) = (handed_by is null)), check (handed_at is null or (paid_at is not null and length(btrim(handed_to)) >= 2))
);
create index hospital_charges_stay on hospital.charges(branch_id, stay_id);

-- ───────────────────────── cleaning supplies ─────────────────────────
create table hospital.supply_items (
  id integer generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id),
  name text not null check (length(btrim(name)) between 2 and 120), unit text not null check (length(btrim(unit)) between 1 and 30),
  stock_item_id uuid references public.inventory_items(id),                    -- the same item in the stores; null = not linked
  minimum numeric(12,3) check (minimum >= 0),
  needs_certificate boolean not null default false, needs_batch boolean not null default false, for_room boolean not null default false,
  certificate_id uuid, payer text check (payer in ('bill', 'service')), sale_price numeric(12,2) check (sale_price >= 0),
  active boolean not null default true, unique (branch_id, name), unique (id, branch_id), foreign key (certificate_id, branch_id) references hospital.files(id, branch_id)
);
create table hospital.supply_moves (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, item_id integer not null, kind text not null check (kind in ('receipt', 'issue', 'room')),
  qty numeric(12,3) not null check (qty > 0),
  supplier text not null default '', batch text not null default '', expiry date,
  place text not null default '', worker text not null default '', visit uuid, stay_id uuid,          -- visit = the lines handed to one room together
  is_test boolean not null, created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  stored_at timestamptz, stored_by uuid references public.admins(id),
  cancelled_at timestamptz, cancelled_by uuid references public.admins(id), cancel_reason text not null default '',
  foreign key (item_id, branch_id) references hospital.supply_items(id, branch_id), foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id),
  check ((kind = 'room') = (stay_id is not null and visit is not null)), check (kind = 'receipt' or (length(btrim(place)) >= 2 and length(btrim(worker)) >= 2)),
  check (kind <> 'receipt' or length(btrim(supplier)) >= 2), check (cancelled_at is null or (stored_at is null and length(btrim(cancel_reason)) >= 3))
);
create index hospital_supply_moves_recent on hospital.supply_moves(branch_id, created_at desc);
create index hospital_supply_moves_item on hospital.supply_moves(item_id);
create table hospital.supply_requests (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, item_id integer not null, qty numeric(12,3) not null check (qty > 0),
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(), closed_at timestamptz,
  foreign key (item_id, branch_id) references hospital.supply_items(id, branch_id)
);
create unique index hospital_supply_requests_one_open on hospital.supply_requests(item_id) where closed_at is null;
create table hospital.supply_standards (
  branch_id uuid not null, item_id integer not null, place text not null, month_qty numeric(12,3) not null check (month_qty >= 0),
  primary key (item_id, place), foreign key (item_id, branch_id) references hospital.supply_items(id, branch_id)
);

-- the hospital's own store of a service (cleaning, hotel): its balance and cost are read
create table hospital.service_stores (branch_id uuid not null references hospital.branches(branch_id), service text not null references hospital.services(code), location_id uuid not null references public.inventory_locations(id), primary key (branch_id, service));

alter table hospital.charges enable row level security;
alter table hospital.supply_items enable row level security;
alter table hospital.supply_moves enable row level security;
alter table hospital.supply_requests enable row level security;
alter table hospital.supply_standards enable row level security;
alter table hospital.service_stores enable row level security;
revoke all on hospital.charges, hospital.supply_items, hospital.supply_moves, hospital.supply_requests, hospital.supply_standards, hospital.service_stores from public, anon, authenticated;

-- ───────────────────────── who lies where, and the places to issue to (kitchen uses the first too) ─────────────────────────
-- the place = the room's name (with the bed when the room has more than one), else unit · bed
create function hospital.stays_now(p_branch uuid) returns table(stay_id uuid, patient_id uuid, patient text, place text, unit text, doctor text, since timestamptz) language sql stable security definer set search_path = pg_catalog, public as $$
  select y.id, y.patient_id, p.full_name,
      case when r.id is null then u.name || ' · ' || d.name when (select count(*) from inpatient.beds z where z.room_id = r.id) > 1 then r.name || ' · ' || d.name else r.name end, u.name, y.doctor, y.started_at
    from inpatient.stay_beds g join inpatient.stays y on y.id = g.stay_id join inpatient.beds d on d.id = g.bed_id join inpatient.units u on u.id = d.unit_id
    left join inpatient.rooms r on r.id = d.room_id join public.patients p on p.id = y.patient_id and p.branch_id = p_branch
   where g.branch_id = p_branch and g.ended_at is null and y.ended_at is null order by u.sort, d.sort, d.id $$;
-- the units of the bed board + the floors and departments the hospital added itself in the setup screen
create function hospital.issue_places(p_branch uuid) returns table(name text, sort integer) language sql stable security definer set search_path = pg_catalog, public as $$
  select q.name, min(q.sort) from (select u.name, u.sort from inpatient.units u where u.branch_id = p_branch union all select z.name, 1000 + z.id from hospital.places z where z.branch_id = p_branch and z.active and z.kind in ('floor', 'department')) q group by q.name $$;
create function hospital.issue_place(p_branch uuid, p text) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin if not exists (select 1 from hospital.issue_places(p_branch) n where n.name = p) then raise exception 'اختر القسم أو الدور'; end if; return p; end $$;

-- a temperature the person typed (a freezer is below zero)
create function hospital.degrees(p text, p_message text) returns numeric language plpgsql immutable set search_path = pg_catalog as $$
begin if coalesce(btrim(p), '') !~ '^-?\d{1,2}(\.\d)?$' then raise exception '%', p_message; end if; return btrim(p)::numeric; end $$;

-- ───────────────────────── cleaning supplies: reading ─────────────────────────
-- what is left: the store's own balance + what was recorded here and is not entered in the stores yet
create function hospital.supply_left(p_item integer) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(case when i.stock_item_id is not null then (select public.inventory_location_balance(z.location_id, i.stock_item_id) from hospital.service_stores z where z.branch_id = i.branch_id and z.service = 'supplies') end, 0)
       + coalesce((select sum(case when m.kind = 'receipt' then m.qty else -m.qty end) from hospital.supply_moves m where m.item_id = i.id and m.stored_at is null and m.cancelled_at is null), 0)
    from hospital.supply_items i where i.id = p_item $$;
create function hospital.supplies_board(p_branch uuid, p jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare money boolean := hospital.has_duty(p_branch, array['hotel_accounts']); setup boolean := hospital.has_duty(p_branch, array['supplies_supervisor']); keeper boolean := hospital.has_duty(p_branch, array['supplies_keeper', 'supplies_supervisor']);
  today date := hospital.day(now()); near integer := hospital.setting_int(p_branch, 'supplies_expiry_days'); store uuid := (select location_id from hospital.service_stores where branch_id = p_branch and service = 'supplies'); v_month date; v_item integer;
begin
  v_month := case when coalesce(p->>'use_month', '') ~ '^20\d{2}-(0[1-9]|1[0-2])$' then ((p->>'use_month') || '-01')::date else date_trunc('month', today)::date end;
  select i.id into v_item from hospital.supply_items i where i.branch_id = p_branch and i.active order by (i.id::text = p->>'use_item') desc, i.for_room, i.id limit 1;
  return hospital.common(p_branch, 'supplies') || jsonb_build_object(
    'can', jsonb_build_object('receive', keeper, 'issue', keeper, 'stock', keeper, 'room', hospital.has_duty(p_branch, array['room_worker', 'supplies_keeper', 'supplies_supervisor']), 'accounts', money, 'setup', setup, 'fix', hospital.has_duty(p_branch, array['nursing_head'])),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'unit', i.unit, 'left', x.v, 'minimum', i.minimum, 'low', coalesce(x.v <= i.minimum, false), 'needs_certificate', i.needs_certificate,
        'needs_batch', i.needs_batch, 'certificate', i.certificate_id, 'for_room', i.for_room, 'linked', i.stock_item_id is not null, 'stock_item', case when setup then i.stock_item_id end,
        'received', exists (select 1 from hospital.supply_moves m where m.item_id = i.id and m.kind = 'receipt' and m.cancelled_at is null),
        'soon', x.v > 0 and exists (select 1 from hospital.supply_moves m where m.item_id = i.id and m.kind = 'receipt' and m.cancelled_at is null and m.expiry <= today + coalesce(near, 0)),
        'request', (select r.qty from hospital.supply_requests r where r.item_id = i.id and r.closed_at is null))
        || case when money then jsonb_build_object('payer', i.payer, 'price', i.sale_price, 'today', (select coalesce(sum(m.qty), 0) from hospital.supply_moves m where m.item_id = i.id and m.kind = 'room' and m.cancelled_at is null and hospital.day(m.created_at) = today)) else '{}' end order by i.id), '[]')
      from hospital.supply_items i cross join lateral (select hospital.supply_left(i.id) v) x where i.branch_id = p_branch and i.active),
    'receipts', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'item', m.item_id, 'name', i.name, 'unit', i.unit, 'qty', m.qty, 'supplier', m.supplier, 'batch', m.batch, 'expiry', m.expiry, 'at', m.created_at) order by m.created_at desc), '[]')
      from (select * from hospital.supply_moves where branch_id = p_branch and kind = 'receipt' and cancelled_at is null order by created_at desc limit 60) m join hospital.supply_items i on i.id = m.item_id),
    'issues', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'item', m.item_id, 'name', i.name, 'unit', i.unit, 'qty', m.qty, 'place', m.place, 'worker', m.worker, 'at', m.created_at) order by m.created_at desc), '[]')
      from hospital.supply_moves m join hospital.supply_items i on i.id = m.item_id where m.branch_id = p_branch and m.kind = 'issue' and m.cancelled_at is null and hospital.day(m.created_at) = today),
    'rooms', (select coalesce(jsonb_agg(jsonb_build_object('visit', v.visit, 'stay', v.stay_id, 'place', v.place, 'patient', (select a.full_name from inpatient.stays y join public.patients a on a.id = y.patient_id where y.id = v.stay_id),
          'worker', v.worker, 'at', v.at, 'lines', v.lines) order by v.at desc), '[]')
      from (select m.visit, m.stay_id, m.place, m.worker, min(m.created_at) at, jsonb_agg(jsonb_build_object('name', i.name, 'qty', m.qty) order by i.id) lines from hospital.supply_moves m join hospital.supply_items i on i.id = m.item_id
             where m.branch_id = p_branch and m.kind = 'room' and m.cancelled_at is null and hospital.day(m.created_at) = today group by 1, 2, 3, 4) v),
    'stays', (select coalesce(jsonb_agg(jsonb_build_object('id', s.stay_id, 'patient', s.patient, 'place', s.place)), '[]') from hospital.stays_now(p_branch) s),
    'issue_places', (select coalesce(jsonb_agg(n.name order by n.sort), '[]') from hospital.issue_places(p_branch) n),
    'workers', (select coalesce(jsonb_agg(z.w order by z.w), '[]') from (select distinct worker w from hospital.supply_moves where branch_id = p_branch and worker <> '') z),
    'suppliers', (select coalesce(jsonb_agg(z.w order by z.w), '[]') from (select distinct supplier w from hospital.supply_moves where branch_id = p_branch and supplier <> '') z),
    'store', store,
    'use', jsonb_build_object('item', v_item, 'month', to_char(v_month, 'YYYY-MM'), 'rows', (select coalesce(jsonb_agg(jsonb_build_object('place', n.name, 'used', coalesce(m.q, 0), 'standard', t.month_qty) order by n.sort), '[]')
      from hospital.issue_places(p_branch) n left join hospital.supply_standards t on t.item_id = v_item and t.place = n.name
      left join (select place, sum(qty) q from hospital.supply_moves where branch_id = p_branch and item_id = v_item and kind = 'issue' and cancelled_at is null
                  and created_at >= v_month::timestamp at time zone 'Africa/Cairo' and created_at < (v_month + interval '1 month')::timestamp at time zone 'Africa/Cairo' group by place) m on m.place = n.name
      where t.month_qty is not null or m.q > 0)))
  -- setup: the stores to pick from (this branch's only) and the movements that still wait for the stores
  || case when keeper then jsonb_build_object(
    'stores', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name) order by l.name), '[]') from public.inventory_locations l where l.branch_id = p_branch and l.active),
    'stock_items', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'name', z.name) order by z.name), '[]') from (select distinct i.id, i.name from public.inventory_movements m join public.inventory_items i on i.id = m.item_id
        where m.location_id = store and i.active) z),
    'waiting', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'kind', m.kind, 'name', i.name, 'unit', i.unit, 'qty', m.qty, 'at', m.created_at, 'place', m.place, 'supplier', m.supplier,
        'linked', i.stock_item_id is not null and store is not null) order by m.created_at desc), '[]')
      from (select * from hospital.supply_moves where branch_id = p_branch and stored_at is null and cancelled_at is null order by created_at desc limit 100) m join hospital.supply_items i on i.id = m.item_id)) else '{}' end
  -- the head of nursing: what was issued to rooms and may still be corrected
  || case when hospital.has_duty(p_branch, array['nursing_head']) then jsonb_build_object('room_lines', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'visit', m.visit, 'stay', m.stay_id, 'name', i.name, 'unit', i.unit, 'qty', m.qty, 'place', m.place, 'worker', m.worker, 'at', m.created_at,
        'patient', (select a.full_name from inpatient.stays y join public.patients a on a.id = y.patient_id where y.id = m.stay_id)) order by m.created_at desc, i.id), '[]')
      from (select * from hospital.supply_moves where branch_id = p_branch and kind = 'room' and stored_at is null and cancelled_at is null order by created_at desc limit 100) m join hospital.supply_items i on i.id = m.item_id)) else '{}' end
  || case when money then jsonb_build_object('charges', (select coalesce(jsonb_agg(jsonb_build_object('stay', c.stay_id, 'place', c.place, 'patient', a.full_name, 'name', c.name, 'qty', c.qty, 'price', c.unit_price, 'payer', c.payer, 'at', c.created_at) order by c.created_at), '[]')
      from hospital.charges c join public.patients a on a.id = c.patient_id where c.branch_id = p_branch and c.service = 'supplies' and c.cancelled_at is null and c.posted_at is null)) else '{}' end;
end $$;
create function public.hospital_supplies(p_branch uuid, p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform hospital.access(p_branch, 'supplies'); return hospital.supplies_board(p_branch, p); end $$;

-- ───────────────────────── cleaning supplies: writing ─────────────────────────
create function hospital.supply_item(p_branch uuid, p_id text) returns hospital.supply_items language plpgsql security definer set search_path = pg_catalog, public as $$
declare i hospital.supply_items;
begin
  select * into i from hospital.supply_items where id::text = p_id and branch_id = p_branch and active for update;     -- the lock: two issues of one item wait for each other
  if not found then raise exception 'اختر الصنف'; end if;
  return i;
end $$;
create function public.hospital_supplies_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; test boolean; i hospital.supply_items; m hospital.supply_moves; q numeric; t text; x text; f uuid; l jsonb; v_visit uuid; s record; was jsonb; d date; v_price numeric; n integer := 0;
begin
  me := hospital.access(p_branch, 'supplies', case when p_action in ('receive', 'certificate', 'request', 'issue', 'stored') then array['supplies_keeper', 'supplies_supervisor']
    when p_action = 'room' then array['room_worker', 'supplies_keeper', 'supplies_supervisor'] when p_action = 'payer' then array['hotel_accounts'] when p_action = 'room_fix' then array['nursing_head']
    when p_action in ('item', 'item_off', 'standard', 'store', 'cancel') then array['supplies_supervisor'] else '{}' end);
  select setup_mode into test from hospital.branches where branch_id = p_branch;

  if p_action = 'receive' then
    i := hospital.supply_item(p_branch, p->>'item'); q := hospital.num(p->>'qty', 0.001, 999999, 'اكتب الكمية'); t := hospital.need(p->>'supplier', 2, 120, 'اكتب اسم المورد');
    x := hospital.need(coalesce(p->>'batch', ''), case when i.needs_batch then 1 else 0 end, 60, 'اكتب رقم التشغيلة');
    if coalesce(p->>'expiry', '') ~ '^20\d{2}-(0[1-9]|1[0-2])$' then d := (((p->>'expiry') || '-01')::date + interval '1 month - 1 day')::date;
    elsif coalesce(p->>'expiry', '') <> '' or i.needs_batch then raise exception 'اكتب تاريخ الصلاحية: الشهر والسنة'; end if;
    if d < hospital.day(now()) then raise exception 'الصلاحية انتهت. لا يُستلم صنف منتهي الصلاحية'; end if;
    if p ? 'certificate' then f := hospital.file_add(p_branch, 'supplies', 'photo', 'شهادة أمان: ' || i.name, p->'certificate', me); end if;
    if f is not null then update hospital.supply_items set certificate_id = f where id = i.id; end if;
    insert into hospital.supply_moves(branch_id, item_id, kind, qty, supplier, batch, expiry, is_test, created_by) values (p_branch, i.id, 'receipt', q, t, x, d, test, me) returning * into m;
    update hospital.supply_requests set closed_at = now() where item_id = i.id and closed_at is null;
    perform hospital.log(p_branch, 'supplies', me, 'received', m.id::text, null, jsonb_build_object('item', i.name, 'qty', q));

  elsif p_action = 'certificate' then
    i := hospital.supply_item(p_branch, p->>'item'); f := hospital.file_add(p_branch, 'supplies', 'photo', 'شهادة أمان: ' || i.name, p->'certificate', me);
    update hospital.supply_items set certificate_id = f where id = i.id;
    perform hospital.log(p_branch, 'supplies', me, 'certificate', i.id::text, to_jsonb(i.certificate_id), to_jsonb(f));

  elsif p_action = 'request' then
    i := hospital.supply_item(p_branch, p->>'item'); q := hospital.num(p->>'qty', 0.001, 999999, 'اكتب الكمية المطلوبة');
    if exists (select 1 from hospital.supply_requests where item_id = i.id and closed_at is null) then raise exception 'يوجد طلب توريد مفتوح لهذا الصنف'; end if;
    insert into hospital.supply_requests(branch_id, item_id, qty, created_by) values (p_branch, i.id, q, me);
    perform hospital.log(p_branch, 'supplies', me, 'requested', i.id::text, null, jsonb_build_object('item', i.name, 'qty', q));

  elsif p_action = 'issue' then
    x := hospital.issue_place(p_branch, p->>'place'); i := hospital.supply_item(p_branch, p->>'item'); q := hospital.num(p->>'qty', 0.001, 999999, 'اكتب الكمية'); t := hospital.need(p->>'worker', 2, 120, 'اكتب اسم العامل المستلم');
    if q > hospital.supply_left(i.id) then raise exception 'الكمية أكبر من المتبقي: % %', trim_scale(hospital.supply_left(i.id)), i.unit; end if;
    insert into hospital.supply_moves(branch_id, item_id, kind, qty, place, worker, is_test, created_by) values (p_branch, i.id, 'issue', q, x, t, test, me) returning * into m;
    perform hospital.log(p_branch, 'supplies', me, 'issued', m.id::text, null, jsonb_build_object('item', i.name, 'qty', q, 'place', x, 'worker', t));

  elsif p_action = 'room' then
    select * into s from hospital.stays_now(p_branch) z where z.stay_id::text = p->>'stay';
    if not found then raise exception 'اختر الغرفة'; end if;
    t := hospital.need(p->>'worker', 2, 120, 'اكتب اسم العامل'); v_visit := gen_random_uuid();
    if jsonb_typeof(p->'lines') is distinct from 'array' then raise exception 'اختر صنفًا واحدًا على الأقل'; end if;
    for l in select z.value from jsonb_array_elements(p->'lines') z order by z.value->>'item' loop
      i := hospital.supply_item(p_branch, l->>'item'); q := hospital.num(l->>'qty', 0.001, 999999, 'اكتب الكمية');
      if not i.for_room then raise exception 'الصنف ليس من مستلزمات الغرف'; end if;
      if q > hospital.supply_left(i.id) then raise exception 'الكمية أكبر من المتبقي: % · % %', i.name, trim_scale(hospital.supply_left(i.id)), i.unit; end if;
      insert into hospital.supply_moves(branch_id, item_id, kind, qty, place, worker, visit, stay_id, is_test, created_by) values (p_branch, i.id, 'room', q, s.place, t, v_visit, s.stay_id, test, me) returning * into m;
      insert into hospital.charges(branch_id, service, source, item_id, stay_id, patient_id, place, name, unit, qty, unit_price, payer, is_test, created_by)
        values (p_branch, 'supplies', m.id::text, i.id, s.stay_id, s.patient_id, s.place, i.name, i.unit, q, i.sale_price, i.payer, test, me);
      n := n + 1;
    end loop;
    if n = 0 then raise exception 'اختر صنفًا واحدًا على الأقل'; end if;
    perform hospital.log(p_branch, 'supplies', me, 'room', v_visit::text, null, jsonb_build_object('stay', s.stay_id, 'place', s.place, 'worker', t, 'lines', p->'lines'));

  elsif p_action = 'room_fix' then                                           -- the right quantity and room; 0 = nothing was issued. Its day, worker, price and payer stay
    t := hospital.need(p->>'reason', 3, 300, 'اكتب سبب التصحيح'); q := hospital.num(p->>'qty', 0, 999999, 'اكتب الكمية الصحيحة');
    select * into m from hospital.supply_moves where id::text = p->>'id' and branch_id = p_branch and kind = 'room' for update;
    if not found or m.cancelled_at is not null then raise exception 'البند غير موجود أو صُحِّح من قبل'; end if;
    if m.stored_at is not null then raise exception 'سُجِّلت الحركة في المخازن. لا يُصحَّح البند من هنا'; end if;
    x := coalesce(nullif(p->>'stay', ''), m.stay_id::text);
    select * into s from hospital.stays_now(p_branch) z where z.stay_id::text = x; if not found and x <> m.stay_id::text then raise exception 'اختر الغرفة الصحيحة'; end if;
    if q = m.qty and x = m.stay_id::text then raise exception 'لم يتغيّر شيء. اكتب الكمية الصحيحة أو اختر الغرفة الصحيحة'; end if;
    perform 1 from hospital.supply_items where id = m.item_id for update; v_visit := gen_random_uuid();
    if exists (select 1 from hospital.charges c where c.service = 'supplies' and c.source = m.id::text and c.posted_at is not null) then raise exception 'أُضيف البند إلى الفاتورة. لا يُصحَّح من هنا'; end if;
    update hospital.supply_moves set cancelled_at = now(), cancelled_by = me, cancel_reason = t where id = m.id;
    update hospital.charges set cancelled_at = now() where service = 'supplies' and source = m.id::text;
    if q > 0 then
      if q > hospital.supply_left(m.item_id) then raise exception 'الكمية أكبر من المتبقي: %', trim_scale(hospital.supply_left(m.item_id)); end if;
      insert into hospital.supply_moves(id, branch_id, item_id, kind, qty, place, worker, visit, stay_id, is_test, created_by, created_at)
        values (v_visit, p_branch, m.item_id, 'room', q, case when x = m.stay_id::text then m.place else s.place end, m.worker, case when x = m.stay_id::text then m.visit else v_visit end, x::uuid, m.is_test, me, m.created_at);
      insert into hospital.charges(branch_id, service, source, item_id, stay_id, patient_id, place, name, unit, qty, unit_price, payer, is_test, created_by, created_at)
        select c.branch_id, c.service, v_visit::text, c.item_id, y.id, y.patient_id, case when x = m.stay_id::text then c.place else s.place end, c.name, c.unit, q, c.unit_price, c.payer, c.is_test, me, c.created_at
          from hospital.charges c, inpatient.stays y where c.service = 'supplies' and c.source = m.id::text and y.id = x::uuid;
    end if;
    perform hospital.log(p_branch, 'supplies', me, 'room_fixed', m.id::text, to_jsonb(m), jsonb_build_object('qty', q, 'stay', x, 'line', case when q > 0 then v_visit end), t);

  elsif p_action = 'payer' then                                              -- accounts, per item. Later issues only; lines that had no decision or no price yet take the first one
    for l in select * from jsonb_array_elements(case when jsonb_typeof(p->'items') = 'array' then p->'items' else '[]' end) loop
      i := hospital.supply_item(p_branch, l->>'item');
      if coalesce(l->>'payer', '') not in ('', 'bill', 'service') then raise exception 'اختر: على المريض أو ضمن الخدمة'; end if;
      v_price := case when coalesce(l->>'price', '') = '' then null else round(hospital.num(l->>'price', 0, 999999, 'اكتب السعر بالأرقام'), 2) end;
      if (i.payer, i.sale_price) is not distinct from (nullif(l->>'payer', ''), v_price) then continue; end if;
      update hospital.supply_items set payer = nullif(l->>'payer', ''), sale_price = v_price where id = i.id;
      update hospital.charges c set payer = coalesce(c.payer, nullif(l->>'payer', '')), unit_price = coalesce(c.unit_price, v_price)
        where c.branch_id = p_branch and c.service = 'supplies' and c.item_id = i.id and c.posted_at is null and c.cancelled_at is null and (c.payer is null or c.unit_price is null);
      perform hospital.log(p_branch, 'supplies', me, 'payer', i.id::text, jsonb_build_object('payer', i.payer, 'price', i.sale_price), jsonb_build_object('payer', nullif(l->>'payer', ''), 'price', v_price));
    end loop;

  elsif p_action = 'item' then
    t := hospital.need(p->>'name', 2, 120, 'اكتب اسم الصنف'); x := hospital.need(p->>'unit', 1, 30, 'اكتب الوحدة');
    v_price := case when coalesce(p->>'minimum', '') = '' then null else hospital.num(p->>'minimum', 0, 999999, 'اكتب الحد الأدنى بالأرقام') end;
    if coalesce(p->>'stock_item', '') <> '' and not exists (select 1 from public.inventory_movements z where z.item_id::text = p->>'stock_item' and z.location_id = (select location_id from hospital.service_stores where branch_id = p_branch and service = 'supplies'))
      then raise exception 'الصنف غير موجود في مخزن المستشفى'; end if;
    if exists (select 1 from hospital.supply_items z where z.branch_id = p_branch and z.name = t and z.id::text is distinct from p->>'id') then raise exception 'يوجد صنف بنفس الاسم'; end if;
    if coalesce(p->>'id', '') = '' then
      insert into hospital.supply_items(branch_id, name, unit, stock_item_id, minimum, needs_certificate, needs_batch, for_room)
        values (p_branch, t, x, nullif(p->>'stock_item', '')::uuid, v_price, coalesce(p->>'needs_certificate', '') = 'true', coalesce(p->>'needs_batch', '') = 'true', coalesce(p->>'for_room', '') = 'true') returning * into i;
      perform hospital.log(p_branch, 'supplies', me, 'item_added', i.id::text, null, to_jsonb(i));
    else
      i := hospital.supply_item(p_branch, p->>'id'); was := to_jsonb(i);
      update hospital.supply_items set name = t, unit = x, stock_item_id = nullif(p->>'stock_item', '')::uuid, minimum = v_price, needs_certificate = coalesce(p->>'needs_certificate', '') = 'true', needs_batch = coalesce(p->>'needs_batch', '') = 'true', for_room = coalesce(p->>'for_room', '') = 'true'
        where id = i.id returning * into i;
      perform hospital.log(p_branch, 'supplies', me, 'item_edited', i.id::text, was, to_jsonb(i));
    end if;

  elsif p_action = 'item_off' then
    i := hospital.supply_item(p_branch, p->>'item');
    if hospital.supply_left(i.id) <> 0 then raise exception 'لا يمكن إيقاف صنف له رصيد'; end if;
    update hospital.supply_items set active = false, name = left(name, 100) || ' (متوقف ' || id || ')' where id = i.id;
    perform hospital.log(p_branch, 'supplies', me, 'item_off', i.id::text, to_jsonb(i), null);

  elsif p_action = 'standard' then
    x := hospital.issue_place(p_branch, p->>'place'); i := hospital.supply_item(p_branch, p->>'item');
    select to_jsonb(z.month_qty) into was from hospital.supply_standards z where z.item_id = i.id and z.place = x;
    if coalesce(p->>'qty', '') = '' then delete from hospital.supply_standards where item_id = i.id and place = x;
    else insert into hospital.supply_standards(branch_id, item_id, place, month_qty) values (p_branch, i.id, x, hospital.num(p->>'qty', 0, 999999, 'اكتب الكمية المعيارية')) on conflict (item_id, place) do update set month_qty = excluded.month_qty; end if;
    perform hospital.log(p_branch, 'supplies', me, 'standard', i.id::text || ' · ' || x, was, p->'qty');

  elsif p_action = 'store' then
    if not exists (select 1 from public.inventory_locations z where z.id::text = p->>'store' and z.branch_id = p_branch and z.active) then raise exception 'اختر مخزنًا من مخازن المستشفى'; end if;
    select to_jsonb(z.location_id) into was from hospital.service_stores z where z.branch_id = p_branch and z.service = 'supplies';
    if was #>> '{}' is distinct from p->>'store' then
      if exists (select 1 from hospital.supply_moves where branch_id = p_branch and stored_at is not null) then raise exception 'سُجِّلت حركات في هذا المخزن. لا يمكن تغييره'; end if;
      insert into hospital.service_stores(branch_id, service, location_id) values (p_branch, 'supplies', (p->>'store')::uuid) on conflict (branch_id, service) do update set location_id = excluded.location_id;
      perform hospital.log(p_branch, 'supplies', me, 'store', p_branch::text, was, p->'store');
    end if;

  elsif p_action in ('stored', 'cancel') then                                  -- stored: entered in the stores by hand · cancel: a wrong line, before it is entered there
    select * into m from hospital.supply_moves where id::text = p->>'id' and branch_id = p_branch for update;
    if not found or m.cancelled_at is not null or m.stored_at is not null then raise exception 'الحركة غير موجودة أو أُغلقت من قبل'; end if;
    select * into i from hospital.supply_items where id = m.item_id for update;
    if p_action = 'cancel' and m.kind = 'room' then raise exception 'صرف الغرفة يصححه رئيس التمريض' using errcode = '42501'; end if;
    if p_action = 'stored' then
      if i.stock_item_id is null or not exists (select 1 from hospital.service_stores where branch_id = p_branch and service = 'supplies') then raise exception 'اربط الصنف بمخزن المستشفى أولًا'; end if;
      update hospital.supply_moves set stored_at = now(), stored_by = me where id = m.id;
      perform hospital.log(p_branch, 'supplies', me, 'stored', m.id::text, null, null);
    else
      t := hospital.need(p->>'reason', 3, 300, 'اكتب سبب الإلغاء');
      if exists (select 1 from hospital.charges c where c.service = 'supplies' and c.source = m.id::text and c.posted_at is not null) then raise exception 'أُضيف البند إلى الفاتورة. لا يُلغى من هنا'; end if;
      update hospital.supply_moves set cancelled_at = now(), cancelled_by = me, cancel_reason = t where id = m.id;
      if hospital.supply_left(i.id) < 0 then raise exception 'صُرف من هذه الكمية. ألغِ الصرف أولًا'; end if;
      update hospital.charges set cancelled_at = now() where service = 'supplies' and source = m.id::text;
      perform hospital.log(p_branch, 'supplies', me, 'cancelled', m.id::text, to_jsonb(m), null, t);
    end if;
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital.supplies_board(p_branch, p);
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on all functions in schema hospital from public, anon, authenticated;
-- grant-decision: hospital.stays_now
-- grant-decision: hospital.issue_places
-- grant-decision: hospital.issue_place
-- grant-decision: hospital.supply_left
-- grant-decision: hospital.supplies_board
-- grant-decision: hospital.supply_item
-- grant-decision: public.hospital_supplies
-- grant-decision: public.hospital_supplies_act
revoke all on function public.hospital_supplies(uuid, jsonb), public.hospital_supplies_act(uuid, text, jsonb) from public, anon;
grant execute on function public.hospital_supplies(uuid, jsonb), public.hospital_supplies_act(uuid, text, jsonb) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
