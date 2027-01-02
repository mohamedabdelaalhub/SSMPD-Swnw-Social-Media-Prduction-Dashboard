-- «دورة الشراء» (Dr. Dina, the financial manager, the head of nursing and the general manager agreed on the steps; the owner approved the draft on 2026-12-31 and its release on 2027-01-01).
--   1 the general manager records the supplier's invoice, new items included, at the purchase price: no stock, no supplier balance, no entry.
--   2 the head of nursing receives and approves the order, whole or with a smaller quantity and a reason: only now the stock, the supplier's balance and the entry, for what was received.
--   3 a return is recorded by the head of nursing, approved by somebody else, and leaves the stock and the supplier's account at the purchase cost.
--   A NEW item is not sold to a patient before its sale price is approved. The price is suggested by the rule that exists already.
-- What is reused, not repeated: inventory_save_catalog (new item), inventory_receive_invoice and its chain (stock, batches, inventory_purchase entry, supplier balance),
--   clinic_finance_supplier_command + supplier_return_batches (return), clinic_finance_supplier_return('review') (its approval), supply_price_hold + supply_price_review (price of a supply),
--   the price of a medicine = its purchase price, and the bell (personal_home_inbox).
-- OFF for every branch. public.purchase_cycle('switch') is for the super admin only and refuses to turn on until each step has a role. NO right is given to anybody by this file:
--   clinic_finance.purchase_rights is created empty.
-- Four functions change by the lines shown below, only from the text they have now (md5 before and after): three receiving functions accept the order that is being received at this moment by the
--   person who receives it, and the return request accepts the return that is being recorded at this moment. personal_home_inbox gets one more source. Every other caller sees no difference.
-- Two triggers do nothing for rows that are not of this cycle. No balance, price, stock or entry that exists is changed.
-- Rollback: supabase/rollbacks/20270103200000_purchase_cycle.rollback.sql · Live dry-run: tests/purchase-cycle-live-rollback.sql
begin;
set local lock_timeout = '5s';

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

notify pgrst, 'reload schema';
commit;
