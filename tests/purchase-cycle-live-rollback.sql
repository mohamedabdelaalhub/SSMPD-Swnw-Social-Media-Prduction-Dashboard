-- live dry-run of 20261231400000_purchase_cycle: everything is undone at the end. Invented people, supplier, items and amounts; no real person is signed in.
-- One row per check: n | result | what. All must be PASS, and the last row says how many there are. No name and no live figure is printed.
begin;
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text, detail text) on commit drop;
create temp table _before on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) h, (select array_agg(x::text order by x::text) from unnest(p.proacl) x) acl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public', 'modreq') and p.prokind = 'f';
create temp table _kept on commit drop as select (select count(*) from public.inventory_movements) m, (select count(*) from clinic_finance.entries) e, (select count(*) from clinic_finance.supplier_events) s,
  (select md5(string_agg(i.id::text || i.current_sale_price || i.pricing_kind, ',' order by i.id)) from public.inventory_items i) p;

-- >>> body >>>
do $$ begin
  if to_regclass('clinic_finance.purchase_orders') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.supply_price_review(text,jsonb)') is null or to_regprocedure('clinic_finance.supply_price_hold(uuid,numeric,numeric)') is null then raise exception 'يلزم تطبيق 20261228180000 أولًا'; end if;
  if to_regprocedure('public.active_branch_id()') is null or public.default_branch_id() is null then raise exception 'نظام الفروع غير مكتمل'; end if;
end $$;

-- ONE row per branch. No row, or enabled = false: the cycle does not exist for the branch
create table clinic_finance.purchase_settings(
  branch_id uuid primary key references public.inventory_branches(id),
  enabled boolean not null default false,
  price_mode text not null default 'approve' check (price_mode in ('approve', 'auto')),   -- THE ONE PLACE of the open question: a person approves the suggested price, or the system applies it at once
  direct_invoice boolean not null default true,                                           -- false: a supplier invoice is accepted through the cycle only
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now());
-- who does each step, by role. Empty until the owner says
create table clinic_finance.purchase_rights(
  branch_id uuid not null references public.inventory_branches(id),
  step text not null check (step in ('record', 'price', 'receive', 'return', 'return_review')),
  role text not null,
  primary key (branch_id, step, role),
  check (role = any (case step when 'record' then array['super_admin', 'general_manager'] when 'receive' then array['head_nursing'] when 'return' then array['head_nursing']
    else array['super_admin', 'general_manager', 'financial_manager'] end)));
create table clinic_finance.purchase_orders(
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.inventory_branches(id),
  no integer not null check (no > 0),
  location_id uuid not null references public.inventory_locations(id),
  supplier_id uuid not null references public.inventory_suppliers(id),
  reference text not null check (length(reference) between 2 and 120),
  invoice_date date not null, document_url text not null default '',
  total numeric(14,2) not null check (total >= 0),
  status text not null default 'recorded' check (status in ('recorded', 'received', 'cancelled')),
  recorded_by uuid not null references public.admins(id), recorded_at timestamptz not null default now(), token uuid not null,
  received_by uuid references public.admins(id), received_at timestamptz, receive_token uuid, receive_payload jsonb,
  request_id uuid unique references public.inventory_requests(id), receipt_id uuid unique references clinic_finance.supplier_receipts(id),
  cancelled_by uuid references public.admins(id), cancelled_at timestamptz, cancel_reason text,
  unique (branch_id, no), unique (recorded_by, token),
  check (received_by is distinct from recorded_by),
  check ((status = 'received') = (received_by is not null and received_at is not null and request_id is not null)),
  check ((status = 'cancelled') = (cancelled_by is not null)));
create unique index purchase_order_reference on clinic_finance.purchase_orders(supplier_id, reference) where status <> 'cancelled';
create index purchase_order_list on clinic_finance.purchase_orders(branch_id, recorded_at desc);
create table clinic_finance.purchase_lines(
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references clinic_finance.purchase_orders(id),
  item_id uuid not null references public.inventory_items(id),
  is_new boolean not null default false,
  quantity numeric(14,3) not null check (quantity > 0),          -- small units, as everywhere in the stores
  package_cost numeric(14,2) not null check (package_cost >= 0),
  received_quantity numeric(14,3) check (received_quantity >= 0 and received_quantity <= quantity),
  difference_reason text, unique (order_id, item_id));
create index purchase_line_item on clinic_finance.purchase_lines(item_id);
-- an item that entered through the cycle: not sold to a patient while pending
create table clinic_finance.purchase_new_items(
  item_id uuid primary key references public.inventory_items(id),
  order_id uuid not null references clinic_finance.purchase_orders(id),
  unit_cost numeric(14,4) not null check (unit_cost > 0),
  status text not null default 'pending' check (status in ('pending', 'approved')),
  price numeric(14,2), approved_by uuid references public.admins(id), approved_at timestamptz,
  check ((status = 'approved') = (approved_at is not null)));
create table clinic_finance.purchase_returns(
  batch_id uuid primary key references clinic_finance.supplier_return_batches(id),
  order_id uuid not null references clinic_finance.purchase_orders(id),
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now());
create index purchase_return_order on clinic_finance.purchase_returns(order_id);
create table clinic_finance.purchase_notices(
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references clinic_finance.purchase_orders(id),
  recipient_admin_id uuid not null references public.admins(id) on delete cascade,
  message text not null, created_at timestamptz not null default now());
create index purchase_notice_recipient on clinic_finance.purchase_notices(recipient_admin_id, created_at desc);
create table clinic_finance.purchase_saved_defs(name text primary key, def text not null);

alter table clinic_finance.purchase_settings enable row level security;
alter table clinic_finance.purchase_rights enable row level security;
alter table clinic_finance.purchase_orders enable row level security;
alter table clinic_finance.purchase_lines enable row level security;
alter table clinic_finance.purchase_new_items enable row level security;
alter table clinic_finance.purchase_returns enable row level security;
alter table clinic_finance.purchase_notices enable row level security;
alter table clinic_finance.purchase_saved_defs enable row level security;
revoke all on clinic_finance.purchase_settings, clinic_finance.purchase_rights, clinic_finance.purchase_orders, clinic_finance.purchase_lines, clinic_finance.purchase_new_items,
  clinic_finance.purchase_returns, clinic_finance.purchase_notices, clinic_finance.purchase_saved_defs from public, anon, authenticated;

-- the branch of a store: no branch (the central store) = the main branch
create function clinic_finance.purchase_store_branch(p_location uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(l.branch_id, public.default_branch_id()) from public.inventory_locations l where l.id = p_location $$;
revoke all on function clinic_finance.purchase_store_branch(uuid) from public, anon, authenticated;

create function clinic_finance.purchase_can(p_branch uuid, p_step text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and coalesce(p_branch = any(public.my_branch_ids()), false)
     and exists (select 1 from clinic_finance.purchase_settings s where s.branch_id = p_branch and s.enabled)
     and exists (select 1 from clinic_finance.purchase_rights r where r.branch_id = p_branch and r.step = p_step and public.has_role(r.role)) $$;
revoke all on function clinic_finance.purchase_can(uuid, text) from public, anon, authenticated;

-- true only inside the transaction in which this person receives this very order. The rows are written by public.purchase_cycle alone
create function clinic_finance.purchase_receiving(p_request uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.purchase_orders o where o.request_id = p_request and o.received_by = public.my_admin_id() and o.received_at = transaction_timestamp()) $$;
revoke all on function clinic_finance.purchase_receiving(uuid) from public, anon, authenticated;
-- and the same for the return this person is recording
create function clinic_finance.purchase_returning(p_payload jsonb) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(p_payload->>'kind' = 'supplier_return', false) and exists (select 1 from clinic_finance.purchase_returns r
      join clinic_finance.purchase_orders o on o.id = r.order_id join public.inventory_movements m on m.reference_type = 'purchase' and m.reference_id = o.request_id and m.id::text = p_payload->>'movement_id'
     where r.batch_id::text = p_payload->>'batch' and r.created_by = public.my_admin_id() and r.created_at = transaction_timestamp()) $$;
revoke all on function clinic_finance.purchase_returning(jsonb) from public, anon, authenticated;

create function clinic_finance.purchase_notify(p_order uuid, p_steps text[], p_message text, p_also uuid default null) returns void language sql security definer set search_path = pg_catalog, public as $$
  insert into clinic_finance.purchase_notices(order_id, recipient_admin_id, message)
  select o.id, a.id, left(p_message || ' — طلبية شراء رقم ' || o.no || ' — ' || s.name || ' — ' || coalesce((select b.name_ar from clinic_finance.branch_list b where b.id = o.branch_id), ''), 300)
    from clinic_finance.purchase_orders o join public.inventory_suppliers s on s.id = o.supplier_id join public.admins a on a.active and a.id is distinct from public.my_admin_id()
   where o.id = p_order and (a.id = p_also or exists (select 1 from clinic_finance.purchase_rights r where r.branch_id = o.branch_id and r.step = any(p_steps)
       and (a.role = r.role or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = r.role))))
     -- only people of the order's branch
     and (a.role in ('super_admin', 'financial_manager') or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('super_admin', 'financial_manager'))
       or exists (select 1 from public.admin_branches ab where ab.admin_id = a.id and ab.branch_id = o.branch_id)
       or (o.branch_id = public.default_branch_id() and not exists (select 1 from public.admin_branches ab where ab.admin_id = a.id))) $$;
revoke all on function clinic_finance.purchase_notify(uuid, text[], text, uuid) from public, anon, authenticated;

create function clinic_finance.purchase_inbox_merge(base jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); extra jsonb; fresh int;
begin
  if me is null or base is null or jsonb_typeof(base->'notices') is distinct from 'array' then return base; end if;
  select jsonb_agg(x.j), count(*) filter (where not (x.j->>'read')::boolean) into extra, fresh from (
    select jsonb_build_object('key', 'purchase:' || n.id, 'type', 'purchase_cycle', 'id', n.order_id, 'at', n.created_at, 'native_read', false, 'message', n.message,
             'read', exists (select 1 from public.personal_notice_reads r where r.admin_id = me and r.notice_key = 'purchase:' || n.id)) j
      from clinic_finance.purchase_notices n join clinic_finance.purchase_orders o on o.id = n.order_id
     where n.recipient_admin_id = me and n.created_at > now() - interval '30 days' and o.branch_id = any(public.my_branch_ids())
       and exists (select 1 from clinic_finance.purchase_settings s where s.branch_id = o.branch_id and s.enabled) order by n.created_at desc limit 30) x;
  if extra is null then return base; end if;
  return base || jsonb_build_object('notices', (select jsonb_agg(v order by (v->>'at')::timestamptz desc) from jsonb_array_elements(base->'notices' || extra) v), 'unread', coalesce((base->>'unread')::int, 0) + fresh);
exception when others then return base;
end $$;
revoke all on function clinic_finance.purchase_inbox_merge(jsonb) from public, anon, authenticated;

-- The stock row of a cycle order goes straight to the store the order was recorded for, and a new item without an approved price does not leave to a patient
create function clinic_finance.purchase_stock_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare loc uuid;
begin
  if new.movement_type = 'receipt' and new.reference_type = 'purchase' then
    select o.location_id into loc from clinic_finance.purchase_orders o where o.request_id = new.reference_id;
    if loc is not null then new.location_id := loc; end if;
  elsif new.movement_type = 'sale' and new.quantity_delta < 0 and exists (select 1 from clinic_finance.purchase_new_items n where n.item_id = new.item_id and n.status = 'pending') then
    raise exception 'سعر بيع «%» بانتظار الاعتماد، ولا يُصرف الصنف لمريض قبل ذلك', (select i.name from public.inventory_items i where i.id = new.item_id) using errcode = '23514', hint = 'price_pending';
  end if;
  return new;
end $$;
revoke all on function clinic_finance.purchase_stock_guard() from public, anon, authenticated;
create trigger a_purchase_cycle before insert on public.inventory_movements for each row execute function clinic_finance.purchase_stock_guard();

-- The approval of a new supply is the existing one (supply_price_review), from whichever screen it is pressed: somebody with the step, and never who recorded the invoice
create function clinic_finance.purchase_price_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_finance.purchase_orders%rowtype; auto boolean;
begin
  select x.* into o from clinic_finance.purchase_new_items n join clinic_finance.purchase_orders x on x.id = n.order_id where n.item_id = new.item_id and n.status = 'pending' for update of n;
  if not found then return new; end if;
  auto := coalesce((select s.price_mode = 'auto' from clinic_finance.purchase_settings s where s.branch_id = o.branch_id), false);
  if not auto then
    if o.recorded_by = new.approved_by then raise exception 'اعتماد سعر البيع لشخص غير من سجّل الفاتورة' using errcode = '42501'; end if;
    if not clinic_finance.purchase_can(o.branch_id, 'price') then raise exception 'اعتماد سعر بيع الأصناف الجديدة ليس من صلاحياتك في هذا الفرع' using errcode = '42501'; end if;
  end if;
  update clinic_finance.purchase_new_items set status = 'approved', price = new.price, approved_by = new.approved_by, approved_at = now() where item_id = new.item_id;
  return new;
end $$;
revoke all on function clinic_finance.purchase_price_guard() from public, anon, authenticated;
create trigger purchase_price_approved after update of status on clinic_finance.supply_price_reviews for each row when (new.status = 'approved' and old.status = 'pending') execute function clinic_finance.purchase_price_guard();

-- «direct_invoice = false»: a supplier invoice enters the stores of the main branch through the cycle only. The setting is true, so nothing is refused, until the owner says otherwise
create function clinic_finance.purchase_direct_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from clinic_finance.purchase_settings s where s.branch_id = public.default_branch_id() and s.enabled and not s.direct_invoice)
     and not exists (select 1 from clinic_finance.purchase_orders o where o.request_id = new.order_id) then
    raise exception 'فاتورة المورد تُسجَّل من «دورة الشراء»'; end if;
  return new;
end $$;
revoke all on function clinic_finance.purchase_direct_guard() from public, anon, authenticated;
create trigger a_purchase_cycle before insert on clinic_finance.supplier_receipts for each row execute function clinic_finance.purchase_direct_guard();

-- the new items of a branch that wait for a price, with the price the EXISTING rules give: the percentages of supply_price_review for a supply, the purchase price for a medicine
create function clinic_finance.purchase_price_rows(p_branch uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare listed jsonb := public.supply_price_review('list');
begin
  return (select coalesce(jsonb_agg(jsonb_build_object('item_id', i.id, 'name', i.name, 'unit', i.base_unit, 'units', i.units_per_pack, 'pack_unit', i.pack_unit, 'cost', coalesce((r.v->>'cost')::numeric, n.unit_cost),
        'medicine', i.pricing_kind = 'medicine', 'review_id', r.v->>'id', 'percent', (r.v->>'percent')::numeric,
        'suggested', case when i.pricing_kind = 'medicine' then clinic_prices.round_unit(round(n.unit_cost, 2)) else (r.v->>'suggested_price')::numeric end,
        'order_id', o.id, 'no', o.no, 'supplier', s.name, 'by', a.name, 'at', o.recorded_at, 'received', o.status = 'received', 'mine', o.recorded_by = public.my_admin_id()) order by o.no, i.name), '[]')
    from clinic_finance.purchase_new_items n join clinic_finance.purchase_orders o on o.id = n.order_id and o.status <> 'cancelled' and o.branch_id = p_branch
    join public.inventory_items i on i.id = n.item_id and i.active join public.inventory_suppliers s on s.id = o.supplier_id left join public.admins a on a.id = o.recorded_by
    left join lateral (select v from jsonb_array_elements(listed) v where v->>'item_id' = n.item_id::text limit 1) r on true
   where n.status = 'pending');
end $$;
revoke all on function clinic_finance.purchase_price_rows(uuid) from public, anon, authenticated;

create function clinic_finance.purchase_price_apply(p_row jsonb, p jsonb) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); i public.inventory_items%rowtype; v numeric := (p_row->>'suggested')::numeric;
begin
  if (p_row->>'medicine')::boolean then
    -- a medicine is sold at its purchase price: approved as it is, never changed here
    if coalesce(p->>'mode', 'suggested') <> 'suggested' then raise exception 'سعر بيع الدواء هو سعر الشراء، ولا يُغيَّر من هنا'; end if;
    select * into i from public.inventory_items where id = (p_row->>'item_id')::uuid and active and pricing_kind = 'medicine' for update;
    if not found or v is null or v <= 0 then raise exception 'تغيّر تسعير الصنف. حدّث الشاشة'; end if;
    if i.current_sale_price is distinct from v then
      insert into public.inventory_price_history(item_id, previous_price, new_price, previous_markup, new_markup, changed_by) values (i.id, i.current_sale_price, v, i.markup_percent, i.markup_percent, me);
      update public.inventory_items set current_sale_price = v, updated_at = now() where id = i.id;
    end if;
    update clinic_finance.purchase_new_items set status = 'approved', price = v, approved_by = me, approved_at = now() where item_id = i.id and status = 'pending';
  else
    if p_row->>'review_id' is null then raise exception 'تغيّر تسعير الصنف. حدّث الشاشة'; end if;
    perform public.supply_price_review('approve', jsonb_build_object('items', jsonb_build_array(jsonb_build_object('id', p_row->>'review_id', 'cost', p_row->'cost')
      || case coalesce(p->>'mode', 'suggested') when 'fixed' then jsonb_build_object('mode', 'fixed', 'price', p->'price') when 'percent' then jsonb_build_object('mode', 'percent', 'percent', p->'percent')
              else jsonb_build_object('mode', 'percent', 'percent', p_row->'percent') end)));
  end if;
end $$;
revoke all on function clinic_finance.purchase_price_apply(jsonb, jsonb) from public, anon, authenticated;

-- one order as a person may see it. p_money = false (nursing): no cost, no amount, no total in the answer
create function clinic_finance.purchase_order_json(p_order uuid, p_money boolean, p_lines boolean) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with o as (select * from clinic_finance.purchase_orders where id = p_order),
  l as (select n.*, i.name, i.base_unit, i.pack_unit, i.units_per_pack, i.track_lots, m.id movement_id, m.unit_cost, t.lot_number, t.expiry_date,
          coalesce(a.waiting, 0) waiting, coalesce(a.returned, 0) returned, coalesce((select w.status from clinic_finance.purchase_new_items w where w.item_id = n.item_id), '') price_state
     from o join clinic_finance.purchase_lines n on n.order_id = o.id join public.inventory_items i on i.id = n.item_id
     left join public.inventory_movements m on m.reference_type = 'purchase' and m.reference_id = o.request_id and m.movement_type = 'receipt' and m.item_id = n.item_id
     left join public.inventory_lots t on t.id = m.lot_id
     left join lateral (select sum(x.quantity) filter (where x.status = 'pending') waiting, sum(x.quantity) filter (where x.status = 'approved') returned
        from clinic_finance.supplier_actions x where x.movement_id = m.id and x.kind = 'supplier_return') a on true)
  select jsonb_build_object('id', o.id, 'no', o.no, 'status', o.status, 'supplier', s.name, 'reference', o.reference, 'invoice_date', o.invoice_date, 'document_url', o.document_url, 'store', k.name,
      'recorded_by', clinic_reception.stores_name(o.recorded_by), 'recorded_at', o.recorded_at, 'received_by', clinic_reception.stores_name(o.received_by), 'received_at', o.received_at,
      'cancelled_by', clinic_reception.stores_name(o.cancelled_by), 'cancel_reason', o.cancel_reason, 'mine', o.recorded_by = public.my_admin_id(),
      'items', (select count(*) from l), 'names', (select string_agg(l.name, '، ' order by l.name) from l),
      'short', coalesce((select bool_or(l.received_quantity < l.quantity) from l), false) and o.status = 'received',
      'prices_waiting', (select count(*) from l where l.price_state = 'pending'),
      'return_state', case when (select sum(l.waiting) from l) > 0 then 'waiting' when (select sum(l.returned) from l) >= (select sum(l.received_quantity) from l) and (select sum(l.returned) from l) > 0 then 'all'
        when (select sum(l.returned) from l) > 0 then 'part' end)
    || case when p_money then jsonb_build_object('supplier_id', o.supplier_id, 'total', o.total, 'receipt_id', o.receipt_id,
        'posted', (select sum(round(l.received_quantity * l.unit_cost, 2)) from l), 'returned_amount', (select coalesce(sum(round(l.returned * l.unit_cost, 2)), 0) from l)) else '{}' end
    || case when p_lines then jsonb_build_object('lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'item', l.name, 'unit', l.base_unit, 'pack_unit', l.pack_unit, 'units', l.units_per_pack,
          'track_lots', l.track_lots, 'is_new', l.is_new, 'quantity', l.quantity, 'received', l.received_quantity, 'reason', l.difference_reason, 'movement_id', l.movement_id, 'lot', nullif(l.lot_number, ''),
          'expiry', l.expiry_date, 'waiting', l.waiting, 'returned', l.returned, 'left', coalesce(l.received_quantity, 0) - l.waiting - l.returned, 'price_state', l.price_state)
          || case when p_money then jsonb_build_object('package_cost', l.package_cost, 'amount', round(l.quantity * l.package_cost / l.units_per_pack, 2)) else '{}' end order by l.name), '[]') from l),
        'returns', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'at', b.created_at, 'by', clinic_reception.stores_name(b.created_by), 'mine', b.created_by = public.my_admin_id(), 'reason', b.reason,
            'status', x.status, 'review_note', x.note, 'reviewed_by', clinic_reception.stores_name(x.who), 'lines', x.lines) || case when p_money then jsonb_build_object('amount', x.amount) else '{}' end order by b.created_at desc), '[]')
          from clinic_finance.purchase_returns r join clinic_finance.supplier_return_batches b on b.id = r.batch_id
          cross join lateral (select min(a.status) status, max(a.review_note) note, (array_agg(a.reviewed_by))[1] who, sum(round(a.quantity * m.unit_cost, 2)) amount,
              jsonb_agg(jsonb_build_object('item', i.name, 'unit', i.base_unit, 'quantity', a.quantity) order by i.name) lines
             from clinic_finance.supplier_actions a join public.inventory_movements m on m.id = a.movement_id join public.inventory_items i on i.id = m.item_id where a.payload->>'batch' = b.id::text) x
         where r.order_id = o.id)) else '{}' end
    from o join public.inventory_suppliers s on s.id = o.supplier_id join public.inventory_locations k on k.id = o.location_id $$;
revoke all on function clinic_finance.purchase_order_json(uuid, boolean, boolean) from public, anon, authenticated;

create function public.purchase_cycle(p_action text, p jsonb default '{}') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  me uuid := public.my_admin_id(); b uuid := public.active_branch_id(); cfg clinic_finance.purchase_settings%rowtype; o clinic_finance.purchase_orders%rowtype; ln clinic_finance.purchase_lines%rowtype;
  sup public.inventory_suppliers%rowtype; loc public.inventory_locations%rowtype; it public.inventory_items%rowtype; bt clinic_finance.supplier_return_batches%rowtype;
  can jsonb; money boolean; x jsonb; y jsonb; tok uuid; ref text; why text; day date; q numeric; pc numeric; total numeric := 0; v uuid; item uuid; fresh boolean; news int := 0; n int := 0; lines jsonb := '[]';
  short boolean := false; was text; left_ numeric; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  p := coalesce(p, '{}');
  if me is null then raise exception 'سجّل الدخول أولًا' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' or octet_length(p::text) > 60000 then raise exception 'طلب غير صالح'; end if;

  -- THE SWITCH: the super admin only, per branch
  if p_action = 'switch' then
    if not public.has_role('super_admin') then raise exception 'تشغيل دورة الشراء للسوبر أدمن فقط' using errcode = '42501'; end if;
    b := nullif(p->>'branch_id', '')::uuid;
    if not exists (select 1 from clinic_finance.branch_list where id = b and active) then raise exception 'اختر الفرع'; end if;
    insert into clinic_finance.purchase_settings(branch_id) values (b) on conflict do nothing;
    if p ? 'rights' then
      delete from clinic_finance.purchase_rights where branch_id = b;
      insert into clinic_finance.purchase_rights(branch_id, step, role) select b, e->>'step', e->>'role' from jsonb_array_elements(p->'rights') e;
    end if;
    update clinic_finance.purchase_settings set enabled = coalesce((p->>'on')::boolean, enabled), price_mode = coalesce(p->>'price_mode', price_mode),
      direct_invoice = coalesce((p->>'direct_invoice')::boolean, direct_invoice), updated_by = me, updated_at = now() where branch_id = b returning * into cfg;
    if cfg.enabled then
      -- the list of items, their sale price and the supplier's balance are still one for all branches. Every step below is separated by branch already (the live dry-run proves it with two),
      -- but another branch would change the prices of the main one: this line goes away when each branch has its own prices
      if b <> public.default_branch_id() then raise exception 'يلزم فصل أسعار الأصناف وأرصدة الموردين لكل فرع قبل تشغيل دورة الشراء هنا'; end if;
      if not exists (select 1 from public.inventory_locations l where l.active and l.is_main and clinic_finance.purchase_store_branch(l.id) = b) then raise exception 'لا يوجد مخزن رئيسي لهذا الفرع'; end if;
      if (select count(distinct step) from clinic_finance.purchase_rights where branch_id = b) < 5 then raise exception 'حدّد من يقوم بكل خطوة قبل التشغيل'; end if;
    end if;
    insert into public.inventory_audit_events(entity_id, kind, actor_id, detail) values (b, 'purchase_switch', me, case when cfg.enabled then 'تشغيل' else 'إيقاف' end || ' دورة الشراء');
    return to_jsonb(cfg) || jsonb_build_object('rights', (select coalesce(jsonb_agg(jsonb_build_object('step', r.step, 'role', r.role)), '[]') from clinic_finance.purchase_rights r where r.branch_id = b));
  end if;

  if b is not null then
    select * into cfg from clinic_finance.purchase_settings where branch_id = b;
    can := jsonb_build_object('record', clinic_finance.purchase_can(b, 'record'), 'price', clinic_finance.purchase_can(b, 'price'), 'receive', clinic_finance.purchase_can(b, 'receive'),
      'return', clinic_finance.purchase_can(b, 'return'), 'return_review', clinic_finance.purchase_can(b, 'return_review'));
  end if;
  if p_action = 'status' then
    if b is null or not coalesce(cfg.enabled, false) or not exists (select 1 from jsonb_each(can) e where e.value = 'true') then
      return jsonb_build_object('on', false, 'pick_branch', b is null and exists (select 1 from unnest(public.my_branch_ids()) m join clinic_finance.purchase_settings s on s.branch_id = m and s.enabled)); end if;
    return jsonb_build_object('on', true, 'can', can, 'branch', (select name_ar from clinic_finance.branch_list where id = b), 'waiting', jsonb_build_object(
      'receive', case when (can->>'receive')::boolean then (select count(*) from clinic_finance.purchase_orders w where w.branch_id = b and w.status = 'recorded' and w.recorded_by <> me) else 0 end,
      'price', case when (can->>'price')::boolean then (select count(*) from clinic_finance.purchase_new_items w join clinic_finance.purchase_orders z on z.id = w.order_id and z.branch_id = b and z.status <> 'cancelled' and z.recorded_by <> me where w.status = 'pending') else 0 end,
      'return_review', case when (can->>'return_review')::boolean then (select count(*) from clinic_finance.purchase_returns w join clinic_finance.purchase_orders z on z.id = w.order_id and z.branch_id = b
          where w.created_by <> me and exists (select 1 from clinic_finance.supplier_actions a where a.payload->>'batch' = w.batch_id::text and a.status = 'pending')) else 0 end));
  end if;
  if b is null then raise exception 'اختر الفرع أولًا من أعلى الشاشة'; end if;
  if not coalesce(cfg.enabled, false) then raise exception 'دورة الشراء غير مفعّلة في هذا الفرع' using errcode = '42501'; end if;
  if not exists (select 1 from jsonb_each(can) e where e.value = 'true') then raise exception 'دورة الشراء ليست من صلاحياتك في هذا الفرع' using errcode = '42501'; end if;
  money := (can->>'record')::boolean or (can->>'price')::boolean or (can->>'return_review')::boolean;

  if p_action = 'list' then
    return jsonb_build_object('can', can, 'money', money, 'orders', (select coalesce(jsonb_agg(clinic_finance.purchase_order_json(z.id, money, false) order by z.status = 'recorded' desc, z.no desc), '[]')
      from (select id, no, status from clinic_finance.purchase_orders where branch_id = b and (status = 'recorded' or recorded_at > now() - interval '180 days') order by status = 'recorded' desc, no desc limit 200) z));
  end if;

  if p_action = 'context' then
    if not (can->>'record')::boolean then raise exception 'تسجيل فاتورة المورد ليس من صلاحياتك' using errcode = '42501'; end if;
    return jsonb_build_object('today', today, 'price_mode', cfg.price_mode,
      'suppliers', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) order by s.name), '[]') from public.inventory_suppliers s where s.active),
      'stores', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name) order by l.kind = 'central' desc, l.name), '[]') from public.inventory_locations l where l.active and l.is_main and clinic_finance.purchase_store_branch(l.id) = b),
      'categories', (select coalesce(jsonb_agg(c order by c), '[]') from (select distinct category c from public.inventory_items where active) z),
      'items', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'unit', i.base_unit, 'pack_unit', i.pack_unit, 'units', i.units_per_pack) order by i.name), '[]') from public.inventory_items i where i.active));
  end if;

  -- 1) RECORD: a paper only. Nothing enters the store or the supplier's account
  if p_action = 'record' then
    if not (can->>'record')::boolean then raise exception 'تسجيل فاتورة المورد ليس من صلاحياتك' using errcode = '42501'; end if;
    tok := nullif(p->>'token', '')::uuid; if tok is null then raise exception 'طلب غير صالح'; end if;
    perform pg_advisory_xact_lock(hashtextextended('purchase-order:' || b, 0));
    select * into o from clinic_finance.purchase_orders where recorded_by = me and token = tok;
    if found then return clinic_finance.purchase_order_json(o.id, true, true) || jsonb_build_object('repeat', true); end if;
    select * into sup from public.inventory_suppliers where id = nullif(p->>'supplier_id', '')::uuid and active;
    if not found then raise exception 'اختر المورد من القائمة'; end if;
    select * into loc from public.inventory_locations where id = nullif(p->>'location_id', '')::uuid and active and is_main;
    if not found or clinic_finance.purchase_store_branch(loc.id) is distinct from b then raise exception 'اختر مخزنًا رئيسيًا من مخازن هذا الفرع'; end if;
    -- the balance of a supplier is one figure: a supplier with a movement of another branch is registered again under another name for this one
    if exists (select 1 from clinic_finance.purchase_orders z where z.supplier_id = sup.id and z.branch_id <> b and z.status <> 'cancelled')
       or exists (select 1 from clinic_finance.supplier_events e left join public.inventory_movements m on m.id = e.movement_id where e.supplier_id = sup.id and coalesce(clinic_finance.purchase_store_branch(m.location_id), public.default_branch_id()) <> b)
       or (b <> public.default_branch_id() and exists (select 1 from clinic_finance.supplier_actions a where a.supplier_id = sup.id and a.movement_id is null)) then
      raise exception 'لهذا المورد حساب في فرع آخر. سجّله باسم خاص بهذا الفرع حتى لا يختلط الرصيد'; end if;
    ref := btrim(coalesce(p->>'reference', '')); if length(ref) not between 2 and 120 then raise exception 'اكتب رقم فاتورة المورد'; end if;
    if exists (select 1 from clinic_finance.supplier_receipts r where r.supplier_id = sup.id and r.reference = ref) or exists (select 1 from clinic_finance.purchase_orders z where z.supplier_id = sup.id and z.reference = ref and z.status <> 'cancelled') then
      raise exception 'رقم الفاتورة مسجّل من قبل لهذا المورد'; end if;
    day := coalesce(nullif(p->>'invoice_date', '')::date, today); if day > today then raise exception 'راجع تاريخ الفاتورة'; end if;
    why := btrim(coalesce(p->>'document_url', '')); if length(why) > 2000 or (why <> '' and why !~* '^https?://[^[:space:]]+$') then raise exception 'راجع رابط صورة الفاتورة'; end if;
    if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') not between 1 and 30 then raise exception 'أضف من صنف واحد إلى 30 صنفًا'; end if;
    insert into clinic_finance.purchase_orders(branch_id, no, location_id, supplier_id, reference, invoice_date, document_url, total, recorded_by, token)
      values (b, coalesce((select max(z.no) from clinic_finance.purchase_orders z where z.branch_id = b), 0) + 1, loc.id, sup.id, ref, day, why, 0, me, tok) returning * into o;
    for x in select e from jsonb_array_elements(p->'lines') e loop
      fresh := jsonb_typeof(x->'new') is not distinct from 'object'; pc := nullif(x->>'package_cost', '')::numeric; q := nullif(x->>'packs', '')::numeric;
      if fresh then
        y := x->'new';
        if coalesce(pc, 0) <= 0 then raise exception 'اكتب سعر شراء «%»', coalesce(y->>'name', ''); end if;
        item := public.inventory_save_catalog(loc.id, 'item', jsonb_build_object('p_id', null, 'p_sku', '', 'p_name', btrim(coalesce(y->>'name', '')), 'p_category', coalesce(nullif(btrim(y->>'category'), ''), 'عام'),
          'p_base_unit', coalesce(nullif(btrim(y->>'unit'), ''), 'قطعة'), 'p_pack_unit', coalesce(nullif(btrim(y->>'pack_unit'), ''), 'علبة'), 'p_units_per_pack', coalesce(nullif(y->>'units', '')::numeric, 1),
          'p_minimum', 0, 'p_markup', 0, 'p_sale_price', 0,
          'p_use_standard_markup', exists (select 1 from clinic_finance.inventory_pricing_settings z where z.id and z.configured)));
        if coalesce((y->>'medicine')::boolean, false) then perform public.inventory_set_pricing_kind(item, 'medicine'); end if;
        if coalesce((y->>'medicine')::boolean, false) or coalesce((y->>'track_lots')::boolean, false) then perform public.inventory_set_track_lots(item, true); end if;
      else item := nullif(x->>'item_id', '')::uuid; end if;
      select * into it from public.inventory_items where id = item and active;
      if not found then raise exception 'اختر الصنف من القائمة'; end if;
      if exists (select 1 from clinic_finance.purchase_lines z where z.order_id = o.id and z.item_id = it.id) then raise exception 'الصنف «%» مكرر. اجمع كميته في سطر واحد', it.name; end if;
      if q is null or q <= 0 or q > 1000000 or q::text in ('NaN', 'Infinity', '-Infinity') or pc is null or pc < 0 or pc > 100000000 or pc::text in ('NaN', 'Infinity', '-Infinity') or pc <> round(pc, 2) then raise exception 'راجع كمية وسعر «%»', it.name; end if;
      if q * it.units_per_pack <> round(q * it.units_per_pack, 3) then raise exception 'راجع كمية «%»', it.name; end if;
      q := round(q * it.units_per_pack, 3); total := total + round(q * pc / it.units_per_pack, 2);
      insert into clinic_finance.purchase_lines(order_id, item_id, is_new, quantity, package_cost) values (o.id, it.id, fresh, q, pc);
      -- a new item, or one whose first order was cancelled before anybody priced it
      if fresh or exists (select 1 from clinic_finance.purchase_new_items w where w.item_id = it.id and w.status = 'pending') then
        if pc <= 0 or round(pc / it.units_per_pack, 4) <= 0 then raise exception 'اكتب سعر شراء «%»', it.name; end if;
        insert into clinic_finance.purchase_new_items(item_id, order_id, unit_cost) values (it.id, o.id, round(pc / it.units_per_pack, 4))
          on conflict (item_id) do update set order_id = excluded.order_id, unit_cost = excluded.unit_cost;
        if it.pricing_kind <> 'medicine' then
          perform clinic_finance.supply_price_hold(it.id, round(pc / it.units_per_pack, 4), q);
          update clinic_finance.supply_price_reviews set quantity = q where item_id = it.id and status = 'pending';
        end if;
        news := news + 1;
      end if;
    end loop;
    update clinic_finance.purchase_orders z set total = round(coalesce((select sum(round(w.quantity * w.package_cost / i.units_per_pack, 2)) from clinic_finance.purchase_lines w join public.inventory_items i on i.id = w.item_id where w.order_id = z.id), 0), 2) where z.id = o.id;
    if cfg.price_mode = 'auto' and news > 0 then
      for x in select e from jsonb_array_elements(clinic_finance.purchase_price_rows(b)) e where e->>'order_id' = o.id::text loop
        if x->>'suggested' is not null then perform clinic_finance.purchase_price_apply(x, '{}'); news := news - 1; end if;
      end loop;
    end if;
    insert into public.inventory_audit_events(entity_id, kind, actor_id, detail) values (o.id, 'purchase_recorded', me, 'فاتورة مورد مسجلة وغير مستلمة — ' || sup.name || ' — ' || ref);
    perform clinic_finance.purchase_notify(o.id, array['receive'], 'طلبية بانتظار الاستلام والاعتماد');
    if news > 0 then perform clinic_finance.purchase_notify(o.id, array['price'], case when news = 1 then 'صنف جديد بانتظار سعر البيع' else 'أصناف جديدة بانتظار سعر البيع (' || news || ')' end); end if;
    return clinic_finance.purchase_order_json(o.id, true, true) || jsonb_build_object('repeat', false);
  end if;

  if p_action = 'prices' then
    if not ((can->>'price')::boolean or (can->>'record')::boolean) then raise exception 'أسعار البيع ليست من صلاحياتك' using errcode = '42501'; end if;
    return jsonb_build_object('can', can, 'items', clinic_finance.purchase_price_rows(b));
  end if;
  if p_action = 'price' then
    if not (can->>'price')::boolean then raise exception 'اعتماد سعر البيع ليس من صلاحياتك' using errcode = '42501'; end if;
    perform 1 from clinic_finance.purchase_new_items where item_id = nullif(p->>'item_id', '')::uuid for update;
    select e into x from jsonb_array_elements(clinic_finance.purchase_price_rows(b)) e where e->>'item_id' = p->>'item_id';
    if x is null then raise exception 'اعتُمد سعر الصنف من قبل. حدّث الشاشة'; end if;
    if (x->>'mine')::boolean then raise exception 'اعتماد سعر البيع لشخص غير من سجّل الفاتورة' using errcode = '42501'; end if;
    if nullif(p->>'cost', '')::numeric is distinct from (x->>'cost')::numeric then raise exception 'تغيّر سعر شراء «%». حدّث الشاشة', x->>'name'; end if;
    perform clinic_finance.purchase_price_apply(x, p);
    return jsonb_build_object('item_id', x->>'item_id', 'price', (select z.price from clinic_finance.purchase_new_items z where z.item_id = (x->>'item_id')::uuid));
  end if;

  -- everything below is about one order of THIS branch
  select * into o from clinic_finance.purchase_orders where id = nullif(p->>'order_id', '')::uuid for update;
  if not found then raise exception 'الطلبية غير موجودة'; end if;
  if o.branch_id <> b then raise exception 'هذه الطلبية تخص فرعًا آخر' using errcode = '42501'; end if;

  if p_action = 'order' then
    return clinic_finance.purchase_order_json(o.id, money, true) || jsonb_build_object('can', can, 'money', money,
      'can_review_return', (can->>'return_review')::boolean and coalesce(clinic_finance.allowed('review'), false) and coalesce(public.inventory_location_can(o.location_id, 'manage'), false));
  end if;

  if p_action = 'cancel' then
    if not ((can->>'record')::boolean or (can->>'receive')::boolean) then raise exception 'إلغاء الطلبية ليس من صلاحياتك' using errcode = '42501'; end if;
    why := btrim(coalesce(p->>'reason', ''));
    if length(why) not between 3 and 300 then raise exception 'اكتب سبب الإلغاء (3 حروف على الأقل)'; end if;
    if o.status = 'cancelled' then return clinic_finance.purchase_order_json(o.id, money, true); end if;
    if o.status <> 'recorded' then raise exception 'الطلبية استُلمت. استخدم «مرتجع للمورد»'; end if;
    update clinic_finance.purchase_orders set status = 'cancelled', cancelled_by = me, cancelled_at = now(), cancel_reason = why where id = o.id;
    insert into public.inventory_audit_events(entity_id, kind, actor_id, detail) values (o.id, 'purchase_cancelled', me, why);
    perform clinic_finance.purchase_notify(o.id, array['receive'], 'أُلغيت طلبية قبل الاستلام: ' || left(why, 120), o.recorded_by);
    return clinic_finance.purchase_order_json(o.id, money, true);
  end if;

  -- 2) RECEIVE and approve: the existing receiving path, for what was received
  if p_action = 'receive' then
    if not (can->>'receive')::boolean then raise exception 'استلام الطلبية لرئيس التمريض' using errcode = '42501'; end if;
    tok := nullif(p->>'token', '')::uuid; if tok is null then raise exception 'طلب غير صالح'; end if;
    if o.status = 'received' and o.received_by = me and o.receive_token = tok then
      if o.receive_payload is distinct from p then raise exception 'مفتاح طلب مختلف'; end if;
      return clinic_finance.purchase_order_json(o.id, money, true) || jsonb_build_object('repeat', true); end if;
    if o.status <> 'recorded' then raise exception 'الطلبية غير متاحة للاستلام. حدّث الشاشة'; end if;
    if o.recorded_by = me then raise exception 'من سجّل الفاتورة لا يستلمها. الاستلام لشخص آخر' using errcode = '42501'; end if;
    perform clinic_finance.lock_day();
    if jsonb_typeof(p->'lines') is distinct from 'array' or (select count(distinct e->>'line_id') from jsonb_array_elements(p->'lines') e) <> (select count(*) from clinic_finance.purchase_lines z where z.order_id = o.id)
       or jsonb_array_length(p->'lines') <> (select count(*) from clinic_finance.purchase_lines z where z.order_id = o.id) then raise exception 'سجّل المستلم من كل صنف في الطلبية'; end if;
    for x in select e from jsonb_array_elements(p->'lines') e loop
      select * into ln from clinic_finance.purchase_lines where id = nullif(x->>'line_id', '')::uuid and order_id = o.id; if not found then raise exception 'صنف خارج الطلبية'; end if;
      select * into it from public.inventory_items where id = ln.item_id;
      q := nullif(x->>'quantity', '')::numeric; why := btrim(coalesce(x->>'reason', ''));
      if q is null or q < 0 or q::text in ('NaN', 'Infinity', '-Infinity') or q <> round(q, 3) then raise exception 'راجع الكمية المستلمة من «%»', it.name; end if;
      if q > ln.quantity then raise exception 'المستلم من «%» أكبر من الفاتورة. الزيادة تُسجَّل في فاتورة أخرى', it.name; end if;
      if q < ln.quantity then short := true; if length(why) not between 3 and 300 then raise exception 'اكتب سبب اختلاف كمية «%»', it.name; end if; end if;
      update clinic_finance.purchase_lines set received_quantity = q, difference_reason = case when q < ln.quantity then why end where id = ln.id;
      if q > 0 then lines := lines || jsonb_build_array(jsonb_build_object('item_id', it.id, 'quantity', q, 'package_cost', ln.package_cost, 'lot_number', btrim(coalesce(x->>'lot_number', '')),
        'lot_code_missing', it.track_lots and btrim(coalesce(x->>'lot_number', '')) = '', 'production_date', null, 'shelf_life_months', null, 'expiry_date', nullif(x->>'expiry_date', '')));
        if it.track_lots and nullif(x->>'expiry_date', '') is null then raise exception 'اكتب تاريخ انتهاء «%»', it.name; end if; end if;
    end loop;
    if jsonb_array_length(lines) = 0 then raise exception 'لم يُستلم أي صنف. استخدم «إلغاء الطلبية»'; end if;
    select * into sup from public.inventory_suppliers where id = o.supplier_id and active; if not found then raise exception 'المورد غير نشط'; end if;
    -- the approved purchase request of the existing path: asked by who recorded, approved by who receives, for the received quantity
    insert into public.inventory_requests(request_type, requester_id, supplier_name, note, status, reviewer_id, reviewed_at, review_note)
      values ('purchase', o.recorded_by, sup.name, 'دورة الشراء — طلبية ' || o.no || ' — فاتورة ' || o.reference, 'approved', me, now(), case when short then 'استلام بكمية مختلفة' else 'استلام كامل' end) returning id into v;
    insert into public.inventory_request_lines(request_id, item_id, quantity, package_cost, requested_unit_cost)
      select v, i.id, (e->>'quantity')::numeric, (e->>'package_cost')::numeric, round((e->>'package_cost')::numeric / i.units_per_pack, 4) from jsonb_array_elements(lines) e join public.inventory_items i on i.id = (e->>'item_id')::uuid;
    update clinic_finance.purchase_orders set status = 'received', received_by = me, received_at = transaction_timestamp(), receive_token = tok, receive_payload = p, request_id = v where id = o.id;
    was := coalesce(current_setting('clinic_finance.entry_branch', true), ''); perform set_config('clinic_finance.entry_branch', b::text, true);
    v := public.inventory_receive_invoice(v, lines, o.reference, o.invoice_date, o.document_url, tok);
    perform set_config('clinic_finance.entry_branch', was, true);
    update clinic_finance.purchase_orders set receipt_id = v where id = o.id;
    -- the receiving path queues a new item again: it is the same purchase, by the same person
    update clinic_finance.supply_price_reviews r set quantity = z.received_quantity, created_by = o.recorded_by from clinic_finance.purchase_lines z join clinic_finance.purchase_new_items w on w.item_id = z.item_id and w.status = 'pending'
     where z.order_id = o.id and z.received_quantity > 0 and r.item_id = z.item_id and r.status = 'pending';
    insert into public.inventory_audit_events(entity_id, kind, actor_id, detail) values (o.id, 'purchase_received', me, case when short then 'استلام بكمية مختلفة' else 'استلام كامل' end || ' — فاتورة ' || o.reference);
    perform clinic_finance.purchase_notify(o.id, array['return_review'], case when short then 'استُلمت طلبية بكمية مختلفة' else 'استُلمت طلبية واعتُمدت' end, o.recorded_by);
    return clinic_finance.purchase_order_json(o.id, money, true) || jsonb_build_object('repeat', false);
  end if;

  -- 3) RETURN: the existing return request, one per line, waiting for somebody else
  if p_action = 'return' then
    if not (can->>'return')::boolean then raise exception 'تسجيل المرتجع لرئيس التمريض' using errcode = '42501'; end if;
    tok := nullif(p->>'token', '')::uuid; if tok is null then raise exception 'طلب غير صالح'; end if;
    perform clinic_finance.lock_day();
    select * into bt from clinic_finance.supplier_return_batches where created_by = me and token = tok;
    if found then if bt.receipt_id is distinct from o.receipt_id then raise exception 'مفتاح طلب مختلف'; end if; return clinic_finance.purchase_order_json(o.id, money, true) || jsonb_build_object('repeat', true); end if;
    if o.status <> 'received' then raise exception 'المرتجع بعد استلام الطلبية فقط'; end if;
    why := btrim(coalesce(p->>'reason', '')); if length(why) not between 3 and 300 then raise exception 'اكتب سبب المرتجع (3 حروف على الأقل)'; end if;
    if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') not between 1 and 30 or (select count(distinct e->>'line_id') from jsonb_array_elements(p->'lines') e) <> jsonb_array_length(p->'lines') then raise exception 'اختر الأصناف المرتجعة'; end if;
    insert into clinic_finance.supplier_return_batches(receipt_id, reason, created_by, token) values (o.receipt_id, why, me, tok) returning * into bt;
    insert into clinic_finance.purchase_returns(batch_id, order_id, created_by, created_at) values (bt.id, o.id, me, transaction_timestamp());
    for x in select e from jsonb_array_elements(p->'lines') e loop
      select e into y from jsonb_array_elements(clinic_finance.purchase_order_json(o.id, false, true)->'lines') e where e->>'id' = x->>'line_id';
      q := nullif(x->>'quantity', '')::numeric;
      if y is null or y->>'movement_id' is null then raise exception 'الصنف غير مستلم في هذه الطلبية'; end if;
      if q is null or q <= 0 or q::text in ('NaN', 'Infinity', '-Infinity') or q <> round(q, 3) then raise exception 'راجع كمية المرتجع من «%»', y->>'item'; end if;
      if q > (y->>'left')::numeric then raise exception 'المرتجع من «%» أكبر من المستلم المتبقي (%)', y->>'item', (y->>'left')::numeric; end if;
      select public.inventory_location_balance(m.location_id, m.item_id, m.lot_id, false) into left_ from public.inventory_movements m where m.id = (y->>'movement_id')::uuid;
      if q > coalesce(left_, 0) then raise exception 'رصيد «%» في المخزن (%) أقل من المرتجع', y->>'item', coalesce(left_, 0); end if;
      perform public.clinic_finance_supplier_command('request', jsonb_build_object('kind', 'supplier_return', 'movement_id', y->>'movement_id', 'quantity', q, 'reference', 'مرتجع فاتورة ' || o.reference,
        'note', left('مرتجع فاتورة ' || o.reference || ' — طلبية ' || o.no || ' — ' || why, 500), 'batch', bt.id), md5(tok::text || (y->>'movement_id'))::uuid);
      n := n + 1;
    end loop;
    insert into public.inventory_audit_events(entity_id, kind, actor_id, detail) values (o.id, 'purchase_return', me, 'مرتجع بانتظار الاعتماد (' || n || ') — ' || why);
    perform clinic_finance.purchase_notify(o.id, array['return_review'], 'مرتجع للمورد بانتظار الاعتماد', o.recorded_by);
    return clinic_finance.purchase_order_json(o.id, money, true) || jsonb_build_object('repeat', false);
  end if;

  if p_action = 'return_review' then
    if not (can->>'return_review')::boolean then raise exception 'اعتماد المرتجع ليس من صلاحياتك' using errcode = '42501'; end if;
    if not exists (select 1 from clinic_finance.purchase_returns r where r.batch_id = nullif(p->>'return_id', '')::uuid and r.order_id = o.id) then raise exception 'المرتجع غير موجود'; end if;
    perform clinic_finance.lock_day();
    was := coalesce(current_setting('clinic_finance.entry_branch', true), ''); perform set_config('clinic_finance.entry_branch', b::text, true);
    perform public.clinic_finance_supplier_return('review', jsonb_build_object('id', p->>'return_id', 'approve', (p->>'approve')::boolean, 'note', p->>'note'));
    perform set_config('clinic_finance.entry_branch', was, true);
    perform clinic_finance.purchase_notify(o.id, array['return'], case when (p->>'approve')::boolean then 'اعتُمد المرتجع وخُصم من حساب المورد' else 'رُفض المرتجع: ' || left(btrim(coalesce(p->>'note', '')), 120) end, o.recorded_by);
    return clinic_finance.purchase_order_json(o.id, money, true);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.purchase_cycle(text, jsonb) from public, anon;
grant execute on function public.purchase_cycle(text, jsonb) to authenticated;

-- grant-decision: public.personal_home_inbox
-- the existing functions: the text that must be there, and the text there is after
do $patch$
declare f record; oid_ oid; d text; m text;
begin
  for f in select * from (values
    ('public.inventory_receive_invoice(uuid,jsonb,text,date,text,uuid)', '35375e770a3f27ae9c0fcc6b3d9db13e', 'f2ce1adf3528af561b1c142809683b0e', 1,
      $x$not public.inventory_location_can('00000000-0000-4000-8000-000000000001','manage')$x$, $x$not (public.inventory_location_can('00000000-0000-4000-8000-000000000001','manage') or clinic_finance.purchase_receiving(p_order))$x$),
    ('clinic_finance.inventory_document_before_header(uuid,jsonb,text,uuid)', 'f18d5db80c28084dfa376c4a90c484ca', '752df8949889637de23b727aff155d61', 1,
      $x$not public.inventory_location_can('00000000-0000-4000-8000-000000000001','manage')$x$, $x$not (public.inventory_location_can('00000000-0000-4000-8000-000000000001','manage') or clinic_finance.purchase_receiving(p_order))$x$),
    ('clinic_finance.supplier_receive_base(uuid,jsonb,text)', 'ad58234c2b4d8d47368bc07f0ee53907', '7a505d4c35607c679d7c054715bcfa49', 1,
      $x$not public.inventory_location_can('00000000-0000-4000-8000-000000000001','manage')$x$, $x$not (public.inventory_location_can('00000000-0000-4000-8000-000000000001','manage') or clinic_finance.purchase_receiving(p_id))$x$),
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', '19bed8488b54d022c9cf472812ef62b9', '', 1,
      $x$me:=clinic_finance.require_access('create');$x$, $x$me:=case when clinic_finance.purchase_returning(p_payload) then public.my_admin_id() else clinic_finance.require_access('create') end;$x$),
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', '', '01b608b20619e9e099c1ca241eb5a23a', 2,
      $x$or not public.inventory_location_can(m.location_id,'manage') then raise exception 'راجع الحركة$x$, $x$or not (public.inventory_location_can(m.location_id,'manage') or clinic_finance.purchase_returning(p_payload)) then raise exception 'راجع الحركة$x$),
    ('public.personal_home_inbox()', '3851a53ce7f4b841225b17a06844fc0a', 'fec11c5a8247c901a4b8b715ea3fb9e1', 1,
      $x$modreq.ask_inbox_merge(modreq.home_inbox_before_claude_asks())$x$, $x$clinic_finance.purchase_inbox_merge(modreq.ask_inbox_merge(modreq.home_inbox_before_claude_asks()))$x$)) t(sig, before_, after_, step, old_, new_) order by t.step loop
    oid_ := to_regprocedure(f.sig);
    if oid_ is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    d := pg_get_functiondef(oid_); select md5(p.prosrc) into m from pg_proc p where p.oid = oid_;
    if f.before_ <> '' then
      if m <> f.before_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
      insert into clinic_finance.purchase_saved_defs values (f.sig, d);
    end if;
    if (length(d) - length(replace(d, f.old_, ''))) / length(f.old_) <> 1 then raise exception 'موضع التعديل في % غير مطابق. لم يُطبَّق شيء', f.sig; end if;
    execute replace(d, f.old_, f.new_);
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if f.after_ <> '' and m <> f.after_ then raise exception 'نص الدالة % بعد التعديل غير مطابق (%). لم يُطبَّق شيء', f.sig, m; end if;
  end loop;
end $patch$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

insert into _r select 1, not exists (select 1 from clinic_finance.purchase_settings) and not exists (select 1 from clinic_finance.purchase_rights) and (select count(*) from public.inventory_movements) = k.m and (select count(*) from clinic_finance.entries) = k.e
  and (select count(*) from clinic_finance.supplier_events) = k.s and (select md5(string_agg(i.id::text || i.current_sale_price || i.pricing_kind, ',' order by i.id)) from public.inventory_items i) is not distinct from k.p,
  'after the file: off for every branch, no right given, and no price, stock, entry or balance changed' from _kept k;
insert into _r select 2, not has_function_privilege('anon', 'public.purchase_cycle(text,jsonb)', 'execute')
  and not exists (select 1 from pg_proc x join pg_namespace n on n.oid = x.pronamespace where n.nspname = 'clinic_finance' and x.proname like 'purchase\_%' and has_function_privilege('authenticated', x.oid, 'execute'))
  and not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'clinic_finance' and c.relkind = 'r' and c.relname like 'purchase\_%' and (has_table_privilege('authenticated', c.oid, 'select') or not c.relrowsecurity)),
  'one function for signed-in people; the tables and the helpers are closed';

create temp table _w(k text primary key, a uuid default gen_random_uuid(), u uuid default gen_random_uuid(), role text) on commit drop;
insert into _w(k, role) values ('owner', 'super_admin'), ('general', 'general_manager'), ('money', 'financial_manager'), ('head', 'head_nursing'), ('nurse', 'nursing'), ('desk', 'reception'), ('off', 'head_nursing'), ('general2', 'general_manager'), ('head2', 'head_nursing');
-- the server wants an auth.users row behind every admin. The people are made with the triggers off (no contract and no notice for an invented person); everything after runs with them on
set local session_replication_role = replica;
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', k || '-' || left(a::text, 8) || '@invalid.test', now(), now() from _w;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'تجربة ' || k || ' (rollback)', k || '-' || left(a::text, 8) || '@invalid.test', role, k <> 'off' from _w;
set local session_replication_role = origin;
-- a second, invented branch with its own store: «general2» and «head2» work there and nowhere else
create temp table _b(k text primary key, id uuid) on commit drop;
do $b$
declare b uuid; l uuid; d uuid := public.default_branch_id(); s uuid;
begin
  insert into public.inventory_branches(name) values ('فرع تجربة rollback ' || left(gen_random_uuid()::text, 8)) returning id into b;
  if exists (select 1 from pg_attribute where attrelid = 'public.branch_settings'::regclass and attname = 'entity_id' and not attisdropped) then
    execute 'insert into public.branch_settings(branch_id, sort, entity_id) select $1, 95, s.entity_id from public.branch_settings s where s.branch_id = $2' using b, d;
  else insert into public.branch_settings(branch_id, sort) values (b, 95); end if;
  insert into public.inventory_locations(name, kind, active, is_main, branch_id) values ('مخزن تجربة ب rollback', 'substore', true, true, b) returning id into l;
  insert into public.inventory_locations(name, kind, active, is_main, branch_id) values ('مخزن تجربة أ rollback', 'substore', true, true, d) returning id into s;
  delete from public.admin_branches where admin_id in (select a from _w);
  insert into public.admin_branches(admin_id, branch_id) select a, b from _w where k in ('general2', 'head2');
  insert into public.admin_branches(admin_id, branch_id) select a, d from _w where k in ('general', 'head', 'nurse', 'desk', 'off');
  insert into public.admin_active_branch(admin_id, branch_id) select a, d from _w where k in ('owner', 'money');
  insert into _b values ('home', d), ('second', b), ('store', s), ('store2', l);
end $b$;
create function pg_temp.w(p_k text) returns uuid language sql as $$ select a from _w where k = p_k $$;
create function pg_temp.act(p_k text) returns void language plpgsql as $$
declare x uuid;
begin
  select u into x from _w where k = p_k;
  perform set_config('request.jwt.claims', case when x is null then '' else jsonb_build_object('sub', x, 'role', 'authenticated')::text end, true), set_config('request.jwt.claim.sub', coalesce(x::text, ''), true);
end $$;
create function pg_temp.call(p_k text, p_action text, p jsonb default '{}') returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.act(p_k);
  begin v := public.purchase_cycle(p_action, p); exception when others then v := jsonb_build_object('error', sqlerrm, 'state', sqlstate); end;
  perform pg_temp.act(null); return v;
end $$;
create function pg_temp.balance(p_supplier uuid) returns numeric language sql as $$ select clinic_finance.supplier_balance(p_supplier) $$;
create function pg_temp.stock(p_store uuid, p_item uuid) returns numeric language sql as $$ select coalesce(sum(quantity_delta), 0) from public.inventory_movements where location_id = p_store and item_id = p_item $$;
-- what one order wrote in the books: source, account, amount (debit +)
create function pg_temp.posted(p_order uuid) returns text language sql as $$
  with o as (select * from clinic_finance.purchase_orders where id = p_order), src as (select m.id from o join public.inventory_movements m on m.reference_type = 'purchase' and m.reference_id = o.request_id
    union select a.id from clinic_finance.purchase_returns r join clinic_finance.supplier_actions a on a.payload->>'batch' = r.batch_id::text where r.order_id = p_order)
  select coalesce(string_agg(z.source || ' ' || z.account || ' ' || z.v, ', ' order by z.source, z.account), '') from (select e.source, l.account, sum(l.debit - l.credit)::numeric(14,2) v from src join clinic_finance.entries e on e.source_id = src.id join clinic_finance.lines l on l.entry_id = e.id group by 1, 2) z $$;
create function pg_temp.note(p_k text) returns text language sql as $$ select coalesce((select message from clinic_finance.purchase_notices where recipient_admin_id = pg_temp.w(p_k) order by created_at desc, ctid desc limit 1), '') $$;
create function pg_temp.lines(p_order jsonb, p jsonb) returns jsonb language sql as $$
  select jsonb_agg(jsonb_build_object('line_id', l->>'id', 'quantity', (l->>'quantity')::numeric, 'expiry_date', case when (l->>'track_lots')::boolean then (current_date + 400)::text end) || coalesce(p->(l->>'item'), '{}')) from jsonb_array_elements(p_order->'lines') l $$;

do $t$
declare v jsonb; x jsonb; y jsonb; base jsonb; o1 uuid; o2 uuid; sup uuid; sup2 uuid; old_ uuid; new1 uuid; med uuid; auto uuid; home uuid := (select id from _b where k = 'home'); second uuid := (select id from _b where k = 'second'); store uuid := (select id from _b where k = 'store');
  store2 uuid := (select id from _b where k = 'store2'); d date := (now() at time zone 'Africa/Cairo')::date; bal numeric; rights jsonb := '[{"step":"record","role":"general_manager"},{"step":"price","role":"financial_manager"},{"step":"price","role":"super_admin"},{"step":"receive","role":"head_nursing"},{"step":"return","role":"head_nursing"},{"step":"return_review","role":"general_manager"},{"step":"return_review","role":"financial_manager"}]';
  why text; n_m bigint; n_e bigint; tok uuid := gen_random_uuid(); rtok uuid := gen_random_uuid(); btok uuid := gen_random_uuid();
begin
  -- the switch
  insert into _r select 3, bool_and((pg_temp.call(k, 'status')->>'on')::boolean is false and pg_temp.call(k, 'list') ? 'error' and pg_temp.call(k, 'record') ? 'error' and pg_temp.call(k, 'receive') ? 'error'), 'switched off: nothing opens for anybody' from _w where k <> 'off';
  insert into _r select 4, bool_and(pg_temp.call(k, 'switch', jsonb_build_object('branch_id', home, 'on', true, 'rights', rights))->>'state' = '42501'), 'only the super admin turns it on' from _w where k not in ('owner', 'off');
  insert into _r values (5, pg_temp.call('owner', 'switch', jsonb_build_object('branch_id', home, 'on', true))->>'error' like 'حدّد من يقوم%' and pg_temp.call('owner', 'switch', jsonb_build_object('branch_id', home, 'on', true, 'rights', '[{"step":"receive","role":"reception"}]'::jsonb)) ? 'error', 'it does not turn on before each step has a role, and a step accepts only its own roles');
  insert into _r values (6, pg_temp.call('owner', 'switch', jsonb_build_object('branch_id', second, 'on', true, 'rights', rights))->>'error' like 'يلزم فصل أسعار%', 'another branch waits until prices and supplier balances are separate for each branch');
  v := pg_temp.call('owner', 'switch', jsonb_build_object('branch_id', home, 'on', true, 'rights', rights));
  if v ? 'error' then raise exception 'switch: %', v->>'error'; end if;
  insert into _r select 7, bool_and((pg_temp.call(k, 'status')->>'on')::boolean = (k in ('owner', 'general', 'money', 'head'))), 'on in the first branch: seen by the people of a step, and by nobody of the other branch' from _w where k <> 'off';

  -- 1) record
  insert into public.inventory_suppliers(name) values ('مورد تجربة rollback ' || left(gen_random_uuid()::text, 8)) returning id into sup;
  insert into public.inventory_suppliers(name) values ('مورد تجربة ب rollback ' || left(gen_random_uuid()::text, 8)) returning id into sup2;
  insert into public.inventory_items(name, category, base_unit, units_per_pack, pricing_kind, fixed_sale_price, current_sale_price, created_by) values ('صنف قائم تجربة rollback', 'عام', 'قطعة', 10, 'fixed', 9, 9, pg_temp.w('owner')) returning id into old_;
  select count(*) into n_m from public.inventory_movements; select count(*) into n_e from clinic_finance.entries;
  base := jsonb_build_object('token', tok, 'supplier_id', sup, 'location_id', store, 'reference', 'RB-100', 'invoice_date', d, 'lines', jsonb_build_array(
    jsonb_build_object('item_id', old_, 'packs', 5, 'package_cost', 40),
    jsonb_build_object('packs', 4, 'package_cost', 100, 'new', jsonb_build_object('name', 'صنف جديد تجربة rollback', 'unit', 'قطعة', 'pack_unit', 'علبة', 'units', 10)),
    jsonb_build_object('packs', 2, 'package_cost', 60, 'new', jsonb_build_object('name', 'دواء جديد تجربة rollback', 'unit', 'أمبول', 'pack_unit', 'علبة', 'units', 1, 'medicine', true))));
  insert into _r select 8, bool_and(pg_temp.call(k, 'record', base)->>'state' = '42501'), 'who may not record is refused' from _w where k in ('money', 'head', 'nurse', 'desk', 'owner');
  insert into _r values (9, pg_temp.call('general', 'record', base || jsonb_build_object('location_id', store2)) ? 'error' and pg_temp.call('general', 'record', base || jsonb_build_object('reference', '')) ? 'error' and pg_temp.call('general', 'record', base || jsonb_build_object('invoice_date', d + 1)) ? 'error'
    and pg_temp.call('general', 'record', base || jsonb_build_object('lines', '[]'::jsonb)) ? 'error' and not exists (select 1 from clinic_finance.purchase_orders), 'a store of another branch, no invoice number, a date after today or no items: refused, nothing written');
  v := pg_temp.call('general', 'record', base); if v ? 'error' then raise exception 'record: %', v->>'error'; end if; o1 := (v->>'id')::uuid;
  select item_id into new1 from clinic_finance.purchase_new_items n join public.inventory_items i on i.id = n.item_id where n.order_id = o1 and i.pricing_kind <> 'medicine';
  select item_id into med from clinic_finance.purchase_new_items n join public.inventory_items i on i.id = n.item_id where n.order_id = o1 and i.pricing_kind = 'medicine';
  insert into _r values (10, v->>'status' = 'recorded' and (v->>'total')::numeric = 720 and new1 is not null and med is not null, 'recorded: total 720.00, two new items made');
  insert into _r values (11, (select count(*) from public.inventory_movements) = n_m and (select count(*) from clinic_finance.entries) = n_e and pg_temp.balance(sup) = 0 and not exists (select 1 from public.inventory_requests where requester_id = pg_temp.w('general')), 'before receipt: no stock, no entry, supplier balance 0.00');
  insert into _r values (12, (pg_temp.call('general', 'record', base)->>'repeat')::boolean and (select count(*) from clinic_finance.purchase_orders) = 1, 'the same token twice: one order');
  insert into _r values (13, pg_temp.call('general', 'record', base || jsonb_build_object('token', gen_random_uuid()))->>'error' like 'رقم الفاتورة%', 'the same invoice number of the same supplier is refused');
  insert into _r values (14, pg_temp.note('head') like 'طلبية بانتظار الاستلام%' and pg_temp.note('money') like 'أصناف جديدة بانتظار سعر البيع (2)%' and pg_temp.note('owner') like 'أصناف جديدة%' and pg_temp.note('head2') = '' and pg_temp.note('general2') = '' and pg_temp.note('nurse') = '' and pg_temp.note('off') = '',
    'notices: head of nursing to receive, the two price people to price; nobody of the other branch, no plain nurse, no stopped account');
  perform pg_temp.act('head'); x := public.personal_home_inbox(); perform pg_temp.act(null);
  insert into _r values (15, exists (select 1 from jsonb_array_elements(x->'notices') z where z->>'type' = 'purchase_cycle' and z->>'id' = o1::text), 'the notice is in the bell');

  -- the sale price
  x := pg_temp.call('money', 'prices')->'items'; y := (select z from jsonb_array_elements(x) z where z->>'item_id' = new1::text);
  insert into _r values (16, jsonb_array_length(x) = 2 and (y->>'cost')::numeric = 10 and (y->>'percent')::numeric = (select t.percent from clinic_finance.supply_price_tiers t where t.min_cost <= 10 order by t.min_cost desc limit 1)
    and (y->>'suggested')::numeric = clinic_prices.round_unit(round(10 * (1 + (y->>'percent')::numeric / 100), 2)), 'a supply: suggested by the percentages that exist already');
  y := (select z from jsonb_array_elements(x) z where z->>'item_id' = med::text);
  insert into _r values (17, (y->>'medicine')::boolean and (y->>'suggested')::numeric = 60, 'a medicine: sale price = purchase price');
  insert into _r values (18, pg_temp.call('general', 'price', jsonb_build_object('item_id', new1, 'cost', 10))->>'state' = '42501' and pg_temp.call('head', 'prices')->>'state' = '42501' and pg_temp.call('money', 'price', jsonb_build_object('item_id', new1, 'cost', 11)) ? 'error'
    and pg_temp.call('money', 'price', jsonb_build_object('item_id', med, 'cost', 60, 'mode', 'fixed', 'price', 90)) ? 'error', 'who recorded does not approve; an old screen is refused; a medicine keeps its purchase price');
  perform pg_temp.act('general');
  begin perform public.supply_price_review('approve', jsonb_build_object('items', jsonb_build_array(jsonb_build_object('id', (select id from clinic_finance.supply_price_reviews where item_id = new1 and status = 'pending'), 'mode', 'fixed', 'price', 5, 'cost', 10)))); y := '{}';
  exception when others then y := jsonb_build_object('state', sqlstate); end; perform pg_temp.act(null);
  insert into _r values (19, y->>'state' = '42501' and (select status from clinic_finance.purchase_new_items where item_id = new1) = 'pending', 'nor from the older price screen');

  -- 2) receive
  y := pg_temp.call('head', 'order', jsonb_build_object('order_id', o1));
  insert into _r values (20, y->>'status' = 'recorded' and not (y::text || pg_temp.call('head', 'list')::text) ~* '"(package_cost|amount|total|posted|cost|unit_cost|returned_amount)":', 'the head of nursing sees items and quantities, no money');
  insert into _r select 21, bool_and(pg_temp.call(k, 'receive', jsonb_build_object('order_id', o1, 'token', gen_random_uuid(), 'lines', pg_temp.lines(y, '{}')))->>'state' = '42501'), 'nobody else receives: not who recorded, not the finance manager, not the super admin' from _w where k in ('general', 'money', 'nurse', 'owner');
  insert into _r values (22, pg_temp.call('head', 'receive', jsonb_build_object('order_id', o1, 'token', gen_random_uuid(), 'lines', pg_temp.lines(y, '{"صنف قائم تجربة rollback":{"quantity":60}}')))->>'error' like '%أكبر من الفاتورة%'
    and pg_temp.call('head', 'receive', jsonb_build_object('order_id', o1, 'token', gen_random_uuid(), 'lines', pg_temp.lines(y, '{"صنف قائم تجربة rollback":{"quantity":30}}')))->>'error' like 'اكتب سبب اختلاف%'
    and pg_temp.call('head', 'receive', jsonb_build_object('order_id', o1, 'token', gen_random_uuid(), 'lines', jsonb_build_array(pg_temp.lines(y, '{}')->0)))->>'error' like 'سجّل المستلم من كل صنف%' and (select count(*) from clinic_finance.entries) = n_e, 'more than the invoice, less without a reason, or a missing item: refused, nothing written');
  x := jsonb_build_object('order_id', o1, 'token', rtok, 'lines', pg_temp.lines(y, '{"صنف قائم تجربة rollback":{"quantity":30,"reason":"وصل 3 علب فقط"}}'));
  v := pg_temp.call('head', 'receive', x); if v ? 'error' then raise exception 'receive: %', v->>'error'; end if;
  insert into _r values (23, v->>'status' = 'received' and (v->>'short')::boolean and pg_temp.stock(store, old_) = 30 and pg_temp.stock(store, new1) = 40 and pg_temp.stock(store, med) = 2 and pg_temp.stock('00000000-0000-4000-8000-000000000001', old_) = 0, 'received with a smaller quantity: the stock is in the store of the order, only what came');
  insert into _r values (24, pg_temp.balance(sup) = 640 and pg_temp.posted(o1) = 'inventory_purchase 1131 640.00, inventory_purchase 2111 -640.00', 'the supplier is owed what was received: 640.00 of 720.00, 1131 / 2111');
  insert into _r select 25, count(*) = 3 and bool_and(e.branch_id = home), 'the entries belong to the branch of the order' from clinic_finance.purchase_orders o join public.inventory_movements m on m.reference_type = 'purchase' and m.reference_id = o.request_id join clinic_finance.entries e on e.source_id = m.id where o.id = o1;
  select count(*) into n_m from public.inventory_movements;
  insert into _r values (26, (pg_temp.call('head', 'receive', x)->>'repeat')::boolean and pg_temp.call('head', 'receive', x || jsonb_build_object('token', gen_random_uuid())) ? 'error' and (select count(*) from public.inventory_movements) = n_m and pg_temp.balance(sup) = 640, 'received once: the same token repeats the answer, another token is refused');
  insert into _r select 27, r.status = 'completed' and r.requester_id = pg_temp.w('general') and r.reviewer_id = pg_temp.w('head'), 'the older stores screen shows it as a finished purchase: asked by one person, approved by another' from public.inventory_requests r join clinic_finance.purchase_orders o on o.request_id = r.id where o.id = o1;

  -- not sold before its price
  begin insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, created_by) values (new1, store, 'sale', -1, 10, pg_temp.w('desk')); y := '{}'; exception when others then y := jsonb_build_object('hint', sqlerrm); end;
  begin insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, created_by) select med, store, m.lot_id, 'sale', -1, 60, pg_temp.w('desk') from public.inventory_movements m where m.item_id = med; x := '{}'; exception when others then x := jsonb_build_object('hint', sqlerrm); end;
  insert into _r values (28, y->>'hint' like '%بانتظار الاعتماد%' and x->>'hint' like '%بانتظار الاعتماد%', 'a new item without an approved price does not leave to a patient, supply and medicine');
  v := pg_temp.call('money', 'price', jsonb_build_object('item_id', new1, 'cost', 10, 'mode', 'fixed', 'price', 17)); y := pg_temp.call('owner', 'price', jsonb_build_object('item_id', med, 'cost', 60));
  insert into _r values (29, (select current_sale_price from public.inventory_items where id = new1) = 17 and (select current_sale_price from public.inventory_items where id = med) = 60 and not exists (select 1 from clinic_finance.purchase_new_items where status = 'pending')
    and pg_temp.call('money', 'price', jsonb_build_object('item_id', new1, 'cost', 10)) ? 'error', 'approved with a change (17.00) and as suggested (60.00), once', coalesce(v->>'error', '') || coalesce(y->>'error', ''));
  begin insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, unit_sale_price, created_by) values (new1, store, 'sale', -1, 10, 17, pg_temp.w('desk')); y := '{"ok":true}'; exception when others then y := jsonb_build_object('hint', sqlerrm); end;
  insert into _r values (30, y ? 'ok' and (select current_sale_price from public.inventory_items where id = old_) = 9, 'after the approval it is sold; the price of the item that was there before is the same', y->>'hint');

  -- 3) return
  v := pg_temp.call('head', 'order', jsonb_build_object('order_id', o1));
  x := jsonb_build_object('order_id', o1, 'token', btok, 'reason', 'علبة تالفة', 'lines', (select jsonb_agg(jsonb_build_object('line_id', l->>'id', 'quantity', 10)) from jsonb_array_elements(v->'lines') l where l->>'item' = 'صنف قائم تجربة rollback'));
  insert into _r values (31, pg_temp.call('general', 'return', x)->>'state' = '42501' and pg_temp.call('nurse', 'return', x) ? 'error' and pg_temp.call('head', 'return', x || jsonb_build_object('reason', '')) ? 'error'
    and pg_temp.call('head', 'return', jsonb_set(x, '{lines,0,quantity}', '31'))->>'error' like '%أكبر من المستلم%' and not exists (select 1 from clinic_finance.purchase_returns), 'a return: the head of nursing only, with a reason, and never more than was received');
  y := pg_temp.call('head', 'return', x); if y ? 'error' then raise exception 'return: %', y->>'error'; end if;
  insert into _r values (32, y->>'return_state' = 'waiting' and pg_temp.balance(sup) = 640 and pg_temp.stock(store, old_) = 30 and pg_temp.note('general') like 'مرتجع للمورد بانتظار%' and pg_temp.note('money') like 'مرتجع للمورد بانتظار%', 'recorded: it reaches the general and the finance manager, and nothing moves yet');
  insert into _r values (33, (pg_temp.call('head', 'return', x)->>'repeat')::boolean and (select count(*) from clinic_finance.purchase_returns) = 1 and pg_temp.call('head', 'return', x || jsonb_build_object('token', gen_random_uuid(), 'lines', jsonb_set(x->'lines', '{0,quantity}', '21')))->>'error' like '%أكبر من المستلم%', 'the same token twice: once; a waiting return is counted in what is left');
  x := jsonb_build_object('order_id', o1, 'return_id', y#>>'{returns,0,id}', 'approve', true, 'note', 'تمت المراجعة');
  insert into _r values (34, pg_temp.call('head', 'return_review', x)->>'state' = '42501', 'who recorded the return does not approve it');
  v := pg_temp.call('general', 'return_review', x); if v ? 'error' then raise exception 'return review: %', v->>'error'; end if;
  insert into _r values (35, v->>'return_state' = 'part' and pg_temp.stock(store, old_) = 20 and pg_temp.balance(sup) = 600 and pg_temp.posted(o1) = 'inventory_purchase 1131 640.00, inventory_purchase 2111 -640.00, supplier_return_credit 1131 -40.00, supplier_return_credit 2111 40.00',
    'approved: the stock and the supplier''s balance go down at the purchase cost, 640.00 to 600.00', coalesce(v->>'error', pg_temp.posted(o1)));
  insert into _r select 36, count(*) = 1 and bool_and(e.description like '%مرتجع فاتورة RB-100%' and e.branch_id = home), 'the entry of the return names the original invoice and belongs to the same branch' from clinic_finance.purchase_returns r join clinic_finance.supplier_actions a on a.payload->>'batch' = r.batch_id::text join clinic_finance.entries e on e.source_id = a.id and e.source = 'supplier_return_credit' where r.order_id = o1;
  v := pg_temp.call('head', 'order', jsonb_build_object('order_id', o1));
  y := pg_temp.call('head', 'return', jsonb_build_object('order_id', o1, 'token', gen_random_uuid(), 'reason', 'إرجاع الباقي', 'lines', (select jsonb_agg(jsonb_build_object('line_id', l->>'id', 'quantity', case when l->>'item' = 'صنف جديد تجربة rollback' then 39 else (l->>'left')::numeric end)) from jsonb_array_elements(v->'lines') l)));
  if y ? 'error' then raise exception 'return the rest: %', y->>'error'; end if;
  v := pg_temp.call('general', 'return_review', jsonb_build_object('order_id', o1, 'return_id', (select z->>'id' from jsonb_array_elements(y->'returns') z where z->>'status' = 'pending'), 'approve', true, 'note', 'تمت المراجعة'));
  insert into _r values (37, pg_temp.balance(sup) = 10 and pg_temp.stock(store, old_) = 0 and pg_temp.stock(store, new1) = 0 and pg_temp.stock(store, med) = 0, 'the rest returned: the balance is the one piece that was sold (10.00), and no stock below zero', coalesce(v->>'error', pg_temp.balance(sup)::text));
  v := pg_temp.call('head', 'order', jsonb_build_object('order_id', o1));
  insert into _r values (38, pg_temp.call('head', 'return', jsonb_build_object('order_id', o1, 'token', gen_random_uuid(), 'reason', 'مرة أخرى', 'lines', (select jsonb_agg(jsonb_build_object('line_id', l->>'id', 'quantity', 1)) from jsonb_array_elements(v->'lines') l where l->>'item' = 'صنف جديد تجربة rollback')))->>'error' like 'رصيد %أقل من المرتجع%', 'a piece that already left the store is not returned');

  -- cancel, a closed day, the other branch
  v := pg_temp.call('general', 'record', jsonb_build_object('token', gen_random_uuid(), 'supplier_id', sup, 'location_id', store, 'reference', 'RB-101', 'lines', jsonb_build_array(jsonb_build_object('packs', 1, 'package_cost', 30, 'new', jsonb_build_object('name', 'صنف ملغى تجربة rollback', 'units', 1)))));
  o2 := (v->>'id')::uuid; auto := (select item_id from clinic_finance.purchase_new_items where order_id = o2);
  v := pg_temp.call('head', 'cancel', jsonb_build_object('order_id', o2, 'reason', 'لم تصل البضاعة'));
  insert into _r values (39, v->>'status' = 'cancelled' and pg_temp.call('head', 'receive', jsonb_build_object('order_id', o2, 'token', gen_random_uuid(), 'lines', pg_temp.lines(v, '{}'))) ? 'error' and pg_temp.call('head', 'cancel', jsonb_build_object('order_id', o1, 'reason', 'بعد الاستلام')) ? 'error' and jsonb_array_length(pg_temp.call('money', 'prices')->'items') = 0,
    'cancelled before receipt with a reason: not received after, its item not in the price list; a received order is not cancelled', v->>'error');
  v := pg_temp.call('general', 'record', jsonb_build_object('token', gen_random_uuid(), 'supplier_id', sup, 'location_id', store, 'reference', 'RB-101', 'lines', jsonb_build_array(jsonb_build_object('item_id', auto, 'packs', 1, 'package_cost', 32)))); o2 := (v->>'id')::uuid;
  insert into _r values (40, (pg_temp.call('money', 'prices')#>>'{items,0,cost}')::numeric = 32, 'ordered again: the same item waits for a price at the new cost', v->>'error');
  begin
    perform set_config('session_replication_role', 'replica', true); insert into clinic_finance.periods(closed_through, created_by) values (d, pg_temp.w('owner')) on conflict do nothing; perform set_config('session_replication_role', 'origin', true);
    v := pg_temp.call('head', 'receive', jsonb_build_object('order_id', o2, 'token', gen_random_uuid(), 'lines', pg_temp.lines(v, '{}'))); y := pg_temp.call('head', 'return', jsonb_build_object('order_id', o1, 'token', gen_random_uuid(), 'reason', 'يوم مقفل', 'lines', '[]'::jsonb));
    raise exception 'undo';
  exception when others then if sqlerrm <> 'undo' then raise; end if; end;
  insert into _r values (41, v->>'error' = 'الفترة المالية مقفلة' and y->>'error' = 'الفترة المالية مقفلة', 'a closed finance day refuses the receipt and the return', coalesce(v->>'error', '') || ' / ' || coalesce(y->>'error', ''));
  insert into _r select 42, bool_and(pg_temp.call(k, 'list')->>'state' = '42501' and pg_temp.call(k, 'order', jsonb_build_object('order_id', o1))->>'state' = '42501'), 'the other branch, still off: refused' from _w where k in ('general2', 'head2');
  insert into clinic_finance.purchase_settings(branch_id, enabled) values (second, true) on conflict (branch_id) do update set enabled = true;
  insert into clinic_finance.purchase_rights(branch_id, step, role) select second, step, role from clinic_finance.purchase_rights where branch_id = home on conflict do nothing;
  insert into _r values (43, jsonb_array_length(pg_temp.call('head2', 'list')->'orders') = 0 and pg_temp.call('head2', 'order', jsonb_build_object('order_id', o2))->>'error' like '%فرعًا آخر%' and pg_temp.call('head2', 'receive', jsonb_build_object('order_id', o2, 'token', gen_random_uuid()))->>'error' like '%فرعًا آخر%' and jsonb_array_length(pg_temp.call('general2', 'list')->'orders') = 0,
    'both branches on: neither list, order nor receipt of the other one');
  insert into _r values (44, pg_temp.call('general2', 'record', jsonb_build_object('token', gen_random_uuid(), 'supplier_id', sup, 'location_id', store2, 'reference', 'RB-9', 'lines', jsonb_build_array(jsonb_build_object('item_id', old_, 'packs', 1, 'package_cost', 40))))->>'error' like 'لهذا المورد حساب في فرع آخر%'
    and pg_temp.call('general2', 'record', jsonb_build_object('token', gen_random_uuid(), 'supplier_id', sup2, 'location_id', store, 'reference', 'RB-9', 'lines', jsonb_build_array(jsonb_build_object('item_id', old_, 'packs', 1, 'package_cost', 40)))) ? 'error', 'the balance of one supplier never holds two branches, and a branch buys only into its own store');
  v := pg_temp.call('general2', 'record', jsonb_build_object('token', gen_random_uuid(), 'supplier_id', sup2, 'location_id', store2, 'reference', 'RB-9', 'lines', jsonb_build_array(jsonb_build_object('item_id', old_, 'packs', 1, 'package_cost', 40))));
  y := pg_temp.call('head', 'receive', jsonb_build_object('order_id', v->>'id', 'token', gen_random_uuid())); bal := pg_temp.balance(sup);
  x := pg_temp.call('head2', 'receive', jsonb_build_object('order_id', v->>'id', 'token', gen_random_uuid(), 'lines', pg_temp.lines(v, '{}')));
  insert into _r select 45, v->>'no' = '1' and y->>'error' like '%فرعًا آخر%' and x->>'status' = 'received' and pg_temp.stock(store2, old_) = 10 and pg_temp.stock(store, old_) = 0 and pg_temp.balance(sup2) = 40 and pg_temp.balance(sup) = bal and (select bool_and(e.branch_id = second) from clinic_finance.purchase_orders o join public.inventory_movements m on m.reference_id = o.request_id join clinic_finance.entries e on e.source_id = m.id where o.id = (v->>'id')::uuid),
    'the second branch buys: its own numbering, store, supplier balance and entry; nothing moves in the first', coalesce(v->>'error', x->>'error');
  insert into _r values (46, pg_temp.note('head') not like '%طلبية شراء رقم 1 — مورد تجربة ب%' and pg_temp.note('head2') like 'طلبية بانتظار الاستلام%', 'and its notices reach its own people only');

  -- the two settings of the open questions
  v := pg_temp.call('owner', 'switch', jsonb_build_object('branch_id', home, 'price_mode', 'auto'));
  v := pg_temp.call('general', 'record', jsonb_build_object('token', gen_random_uuid(), 'supplier_id', sup, 'location_id', store, 'reference', 'RB-102', 'lines', jsonb_build_array(jsonb_build_object('packs', 1, 'package_cost', 100, 'new', jsonb_build_object('name', 'صنف آلي تجربة rollback', 'units', 10)))));
  insert into _r select 47, i.current_sale_price = clinic_prices.round_unit(round(10 * (1 + (select t.percent from clinic_finance.supply_price_tiers t where t.min_cost <= 10 order by t.min_cost desc limit 1) / 100), 2)) and n.status = 'approved', 'price_mode = auto: the suggested price is applied at once, by the same rule', v->>'error'
    from clinic_finance.purchase_new_items n join public.inventory_items i on i.id = n.item_id where n.order_id = (v->>'id')::uuid;
  y := pg_temp.call('owner', 'switch', jsonb_build_object('branch_id', home, 'direct_invoice', false)); perform pg_temp.act('general');
  begin perform public.inventory_direct_invoice('save', jsonb_build_object('token', gen_random_uuid(), 'supplier_id', sup, 'location_id', store, 'reference', 'RB-103', 'invoice_date', d, 'lines', jsonb_build_array(jsonb_build_object('item_id', old_, 'quantity', 10, 'package_cost', 40)))); x := '{}'; exception when others then x := jsonb_build_object('error', sqlerrm); end;
  perform pg_temp.act(null); y := pg_temp.call('owner', 'switch', jsonb_build_object('branch_id', home, 'direct_invoice', true)); perform pg_temp.act('general');
  begin perform public.inventory_direct_invoice('save', jsonb_build_object('token', gen_random_uuid(), 'supplier_id', sup, 'location_id', store, 'reference', 'RB-104', 'invoice_date', d, 'lines', jsonb_build_array(jsonb_build_object('item_id', old_, 'quantity', 10, 'package_cost', 40)))); y := '{"ok":true}'; exception when others then y := jsonb_build_object('error', sqlerrm); end;
  perform pg_temp.act(null);
  insert into _r values (48, x->>'error' like '%دورة الشراء%' and y ? 'ok', 'the direct supplier invoice of today: works as it is, and is refused only when the setting says so', y->>'error');
  v := pg_temp.call('owner', 'switch', jsonb_build_object('branch_id', home, 'on', false)); perform pg_temp.act('head'); x := public.personal_home_inbox(); perform pg_temp.act(null);
  insert into _r values (49, (pg_temp.call('head', 'status')->>'on')::boolean is false and not exists (select 1 from jsonb_array_elements(x->'notices') z where z->>'type' = 'purchase_cycle'), 'switched off again: no screen and no notice');
exception when others then get stacked diagnostics why = pg_exception_context; insert into _r values (99, false, 'stopped', sqlerrm || ' @ ' || left(why, 300));
end $t$;

-- the way back, on an empty cycle
delete from clinic_finance.purchase_notices; delete from clinic_finance.purchase_returns; delete from clinic_finance.purchase_new_items; delete from clinic_finance.purchase_lines; delete from clinic_finance.purchase_orders;
-- >>> rollback >>>
do $$
declare r record; m text;
begin
  if to_regclass('clinic_finance.purchase_orders') is null then raise exception 'الملف غير مطبّق'; end if;
  if exists (select 1 from clinic_finance.purchase_orders) then raise exception 'سُجّلت طلبيات بالفعل: أوقف دورة الشراء بدل حذفها'; end if;
  for r in select * from (values
    ('public.inventory_receive_invoice(uuid,jsonb,text,date,text,uuid)', 'f2ce1adf3528af561b1c142809683b0e', '35375e770a3f27ae9c0fcc6b3d9db13e'),
    ('clinic_finance.inventory_document_before_header(uuid,jsonb,text,uuid)', '752df8949889637de23b727aff155d61', 'f18d5db80c28084dfa376c4a90c484ca'),
    ('clinic_finance.supplier_receive_base(uuid,jsonb,text)', '7a505d4c35607c679d7c054715bcfa49', 'ad58234c2b4d8d47368bc07f0ee53907'),
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', '01b608b20619e9e099c1ca241eb5a23a', '19bed8488b54d022c9cf472812ef62b9'),
    ('public.personal_home_inbox()', 'fec11c5a8247c901a4b8b715ea3fb9e1', '3851a53ce7f4b841225b17a06844fc0a')) t(sig, now_, was_) loop
    select md5(prosrc) into m from pg_proc where oid = to_regprocedure(r.sig);
    if m is distinct from r.now_ then raise exception 'نص الدالة % تغيّر بعد هذا الملف (%): ارجع بالأحدث أولًا', r.sig, m; end if;
    execute (select d.def from clinic_finance.purchase_saved_defs d where d.name = r.sig);
    select md5(prosrc) into m from pg_proc where oid = to_regprocedure(r.sig);
    if m is distinct from r.was_ then raise exception 'نص الدالة % بعد الرجوع غير مطابق (%)', r.sig, m; end if;
  end loop;
end $$;
drop trigger a_purchase_cycle on public.inventory_movements;
drop trigger a_purchase_cycle on clinic_finance.supplier_receipts;
drop trigger purchase_price_approved on clinic_finance.supply_price_reviews;
drop function public.purchase_cycle(text, jsonb);
drop function clinic_finance.purchase_order_json(uuid, boolean, boolean);
drop function clinic_finance.purchase_price_apply(jsonb, jsonb);
drop function clinic_finance.purchase_price_rows(uuid);
drop function clinic_finance.purchase_direct_guard();
drop function clinic_finance.purchase_price_guard();
drop function clinic_finance.purchase_stock_guard();
drop function clinic_finance.purchase_inbox_merge(jsonb);
drop function clinic_finance.purchase_notify(uuid, text[], text, uuid);
drop function clinic_finance.purchase_returning(jsonb);
drop function clinic_finance.purchase_receiving(uuid);
drop function clinic_finance.purchase_can(uuid, text);
drop function clinic_finance.purchase_store_branch(uuid);
drop table clinic_finance.purchase_saved_defs, clinic_finance.purchase_notices, clinic_finance.purchase_returns, clinic_finance.purchase_new_items, clinic_finance.purchase_lines,
  clinic_finance.purchase_orders, clinic_finance.purchase_rights, clinic_finance.purchase_settings;
-- <<< rollback <<<
insert into _r select 50, not exists (select 1 from _before b left join pg_proc p on p.oid = to_regprocedure(b.sig) where p.oid is null or md5(pg_get_functiondef(p.oid)) <> b.h or (select array_agg(x::text order by x::text) from unnest(p.proacl) x) is distinct from b.acl)
  and not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public', 'modreq') and p.prokind = 'f' and p.oid::regprocedure::text not in (select sig from _before)), 'the rollback is exact: every function and its rights as before, nothing left';
select n, case when ok then 'PASS' else 'FAIL' end result, what, case when ok then null else detail end detail from _r union all select 100, case when count(*) = 50 and bool_and(ok) then 'PASS' else 'FAIL' end, 'checks: ' || count(*) || ' of 50, failed: ' || count(*) filter (where ok is not true), null from _r order by 1;
rollback;
