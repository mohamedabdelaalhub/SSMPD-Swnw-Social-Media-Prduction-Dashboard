-- «حجز جديد ← بيع مستلزمات»: the immediate supplies sale from any SALE store (owner 2026-12-11, via the main chat: «بيع المستلزمات مش
-- لازم يبقي مع حجز … يبقي عنده اوبشن يبيع اي مستلزم من اي مخزن … بيحصل فوري ويتحصل فوري»; sample approved «موافق، 1 ب و 2 أ»:
-- 1 ب = only the stores the management marks «يتباع منها»; 2 أ = a walk-in buyer gets a quick file, name + phone).
-- Before (20261211600000): one store per sale, and the stores were the nursing «supplies map» (consume_locations) — the same list the
-- nurses consume from, nobody could choose «stores we sell from» separately.
-- Now (additive; the money path of a sale is the SAME as 20261211600000 — one separate invoice, no order / no visit, FEFO cost
-- 5121/1131, revenue 1122/4116, unpaid-only return):
--   1) clinic_reception.sale_locations: the stores reception may sell from, per workspace, chosen by super_admin / general_manager.
--      Seeded with exactly the stores selling is allowed from today (so nothing changes until the management ticks others).
--   2) supply_sale_lines.location_id: each line remembers its own store (a sale can mix stores); NULL on old lines = the sale's store.
--   3) supply_sale_location_ok(ws, loc): the store is linked to the inventory AND marked in sale_locations (the supplies map is no
--      longer read here; it still drives the nurses' consumption, untouched).
--   4) public.clinic_reception_supply_sale (same access 'execute', live only):
--      * 'context'    : + 'stores_admin' (true for super_admin / general_manager, to show «مخازن البيع»).
--      * 'stores'     : (management only) every active inventory-linked store with 'sellable'.
--      * 'set_stores' : (management only) {location_ids:[…]} → exactly these stores are sale stores; audited.
--      * 'sell'       : a line may carry 'location_id' (its own store, must be a sale store); the payload's 'location_id' becomes
--                       optional (defaults to the first line's). Same item twice is refused only from the SAME store.
--      * 'return'     : stock goes back to the line's own store.
--      supply_sale_row: 'location' lists the sale's stores, each line has 'location_id' / 'location'.
-- Collection is NOT changed: «بيع وتحصيل» in the screen = this 'sell', then the usual «تسجيل تحصيل» window opens on that invoice
-- (review / proof / receipt / shift guards stay as they are — owner 2026-11-27 «راجع وعدّل قبل ما الفلوس تتحرك»).
-- The three old bodies are saved in clinic_reception.sale_stores_saved_defs for the rollback.
-- Rollback: supabase/rollbacks/20261211800000_reception_sale_stores.rollback.sql — live dry-run: tests/reception-sale-stores-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$
declare d text;
begin
  if to_regclass('clinic_reception.sale_locations') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.supply_sales') is null or to_regprocedure('public.clinic_reception_supply_sale(uuid,text,jsonb)') is null
     or to_regprocedure('public.has_role(text)') is null or to_regclass('public.inventory_locations') is null
  then raise exception 'طبّق ملف بيع المستلزمات (20261211600000) الأول'; end if;
  -- the live body must still be the 20261211600000 one (this file replaces it whole)
  d := pg_get_functiondef('public.clinic_reception_supply_sale(uuid,text,jsonb)'::regprocedure);
  if (length(d) - length(replace(d, $x$c := clinic_reception.consume(p_workspace, it.id, loc.id, q, 'sale', lid);$x$, ''))) / length($x$c := clinic_reception.consume(p_workspace, it.id, loc.id, q, 'sale', lid);$x$) <> 1
     or position('sale_locations' in d) > 0 or position($x$elsif p_action = 'list' then$x$ in d) = 0
  then raise exception 'دالة بيع المستلزمات على السيرفر اتغيرت عن 20261211600000 — راجع قبل التطبيق'; end if;
end $$;

create table clinic_reception.sale_stores_saved_defs(name text primary key, def text not null);
alter table clinic_reception.sale_stores_saved_defs enable row level security;
revoke all on clinic_reception.sale_stores_saved_defs from public, anon, authenticated;
insert into clinic_reception.sale_stores_saved_defs values
  ('clinic_reception_supply_sale', pg_get_functiondef('public.clinic_reception_supply_sale(uuid,text,jsonb)'::regprocedure)),
  ('supply_sale_row', pg_get_functiondef('clinic_reception.supply_sale_row(uuid)'::regprocedure)),
  ('supply_sale_location_ok', pg_get_functiondef('clinic_reception.supply_sale_location_ok(uuid,uuid)'::regprocedure));

-- 1) the sale stores, seeded with what is allowed today (old rule), so the switch changes nothing by itself
create table clinic_reception.sale_locations(
  workspace_id uuid not null references clinic_reception.workspaces(id),
  location_id uuid not null references clinic_reception.locations(id),
  marked_by uuid references public.admins(id),
  marked_at timestamptz not null default now(),
  primary key (workspace_id, location_id));
alter table clinic_reception.sale_locations enable row level security;
revoke all on clinic_reception.sale_locations from public, anon, authenticated;
insert into clinic_reception.sale_locations(workspace_id, location_id)
  select l.workspace_id, l.id from clinic_reception.locations l join clinic_reception.workspaces w on w.id = l.workspace_id and w.mode = 'live'
   where clinic_reception.supply_sale_location_ok(l.workspace_id, l.id);

-- 2) each line's own store
alter table clinic_reception.supply_sale_lines add column location_id uuid references clinic_reception.locations(id);

-- 3) a sale store = linked to the inventory and marked by the management
create or replace function clinic_reception.supply_sale_location_ok(p_workspace uuid, p_location uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.locations l where l.id = p_location and l.workspace_id = p_workspace and l.inventory_location_id is not null)
     and exists (select 1 from clinic_reception.sale_locations s where s.workspace_id = p_workspace and s.location_id = p_location)
$$;
revoke all on function clinic_reception.supply_sale_location_ok(uuid, uuid) from public, anon, authenticated;

-- 4) the row and the RPC (the 20261211600000 bodies with the per-line store; nothing else in them changes)
create or replace function clinic_reception.supply_sale_row(p_sale uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', s.id, 'created_at', s.created_at, 'by', clinic_reception.admin_name(s.created_by),
    'patient_id', s.patient_id, 'file_no', p.file_no, 'patient', p.name,
    'invoice_id', i.id, 'invoice_no', i.invoice_no, 'amount', i.amount, 'due', clinic_reception.due(i.id),
    'location', coalesce((select string_agg(distinct ll.name, '، ') from clinic_reception.supply_sale_lines x2
        join clinic_reception.locations ll on ll.id = coalesce(x2.location_id, s.location_id) where x2.sale_id = s.id), l.name), 'note', s.note,
    'lines', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'item_id', x.item_id, 'item', it.name, 'unit', it.unit,
        'quantity', x.quantity, 'sale_price', x.sale_price, 'amount', x.amount, 'returned_qty', x.returned_qty,
        'returned_amount', x.returned_amount, 'location_id', coalesce(x.location_id, s.location_id), 'location', xl.name) order by it.name)
      from clinic_reception.supply_sale_lines x join clinic_reception.items it on it.id = x.item_id
      join clinic_reception.locations xl on xl.id = coalesce(x.location_id, s.location_id) where x.sale_id = s.id), '[]'::jsonb))
  from clinic_reception.supply_sales s join clinic_reception.patients p on p.id = s.patient_id
  join clinic_reception.invoices i on i.id = s.invoice_id join clinic_reception.locations l on l.id = s.location_id
  where s.id = p_sale
$$;
revoke all on function clinic_reception.supply_sale_row(uuid) from public, anon, authenticated;

create or replace function public.clinic_reception_supply_sale(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; ws clinic_reception.workspaces%rowtype; prev clinic_reception.commands%rowtype; tok uuid; out jsonb;
  pat clinic_reception.patients%rowtype; loc clinic_reception.locations%rowtype; inv clinic_reception.invoices%rowtype;
  it clinic_reception.items%rowtype; ln clinic_reception.supply_sale_lines%rowtype; sale clinic_reception.supply_sales%rowtype;
  x jsonb; q numeric; price numeric; amt numeric; total numeric := 0; c numeric; sid uuid; lid uuid; rid uuid; vis uuid; names text := '';
  dims jsonb; seen text[] := '{}'; lloc clinic_reception.locations%rowtype; why text; remaining numeric; need numeric; take numeric; m record; mv uuid; rcost numeric := 0;
  qtext text; n int;
begin
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' or octet_length(p_payload::text) > 20000 then raise exception 'طلب غير صالح'; end if;
  select * into ws from clinic_reception.workspaces where id = p_workspace;
  if not found then raise exception 'المساحة غير موجودة'; end if;
  me := clinic_reception.access(p_workspace, 'execute');
  if ws.mode <> 'live' then raise exception 'بيع المستلزمات في المساحة الفعلية بس'; end if;

  if p_action = 'context' then
    if nullif(p_payload->>'appointment_id', '') is not null then
      select p.* into pat from clinic_reception.appointments a join clinic_reception.patients p on p.id = a.patient_id
       where a.id = (p_payload->>'appointment_id')::uuid and a.workspace_id = p_workspace;
    end if;
    return jsonb_build_object(
      'stores_admin', public.has_role('super_admin') or public.has_role('general_manager'),
      'patient', case when pat.id is null then null else jsonb_build_object('id', pat.id, 'file_no', pat.file_no, 'name', pat.name, 'phone', pat.phone) end,
      'locations', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name) order by l.name)
          from clinic_reception.locations l where l.workspace_id = p_workspace and clinic_reception.supply_sale_location_ok(p_workspace, l.id)), '[]'::jsonb),
      'items', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'unit', i.unit, 'sale_price', i.sale_price, 'stock', st.stock) order by i.name)
          from clinic_reception.items i
          join lateral (select jsonb_object_agg(l.id::text, b.qty) stock
                          from clinic_reception.locations l
                          join lateral (select coalesce(sum(pm.quantity_delta), 0) qty from public.inventory_movements pm
                                         where pm.item_id = i.inventory_item_id and pm.location_id = l.inventory_location_id) b on true
                         where l.workspace_id = p_workspace and clinic_reception.supply_sale_location_ok(p_workspace, l.id) and b.qty > 0) st on st.stock is not null
          where i.workspace_id = p_workspace and i.inventory_item_id is not null and i.sale_price > 0
            and exists (select 1 from public.inventory_items pi where pi.id = i.inventory_item_id and pi.active)), '[]'::jsonb));

  elsif p_action = 'stores' then
    -- «مخازن البيع» (owner 2026-12-11 «2 أ / 1 ب»): every store linked to the inventory, ticked when reception may sell from it
    if not (public.has_role('super_admin') or public.has_role('general_manager')) then raise exception 'تحديد مخازن البيع للإدارة بس'; end if;
    return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name,
        'sellable', exists (select 1 from clinic_reception.sale_locations s where s.workspace_id = p_workspace and s.location_id = l.id)) order by l.name)
      from clinic_reception.locations l where l.workspace_id = p_workspace and l.inventory_location_id is not null
        and exists (select 1 from public.inventory_locations il where il.id = l.inventory_location_id and il.active)), '[]'::jsonb);

  elsif p_action = 'set_stores' then
    if not (public.has_role('super_admin') or public.has_role('general_manager')) then raise exception 'تحديد مخازن البيع للإدارة بس'; end if;
    if jsonb_typeof(p_payload->'location_ids') <> 'array' or jsonb_array_length(p_payload->'location_ids') > 100 then raise exception 'طلب غير صالح'; end if;
    if exists (select 1 from jsonb_array_elements_text(p_payload->'location_ids') e(v)
                where not exists (select 1 from clinic_reception.locations l where l.id::text = e.v and l.workspace_id = p_workspace and l.inventory_location_id is not null))
    then raise exception 'مخزن غير معروف'; end if;
    perform 1 from clinic_reception.workspaces where id = p_workspace for update;
    delete from clinic_reception.sale_locations s where s.workspace_id = p_workspace
       and s.location_id::text not in (select e.v from jsonb_array_elements_text(p_payload->'location_ids') e(v));
    insert into clinic_reception.sale_locations(workspace_id, location_id, marked_by)
      select p_workspace, e.v::uuid, me from jsonb_array_elements_text(p_payload->'location_ids') e(v) on conflict do nothing;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'supply_sale_stores', p_workspace, p_payload);
    return public.clinic_reception_supply_sale(p_workspace, 'stores', '{}'::jsonb);

  elsif p_action = 'patients' then
    qtext := trim(coalesce(p_payload->>'q', ''));
    if length(qtext) < 2 then return '[]'::jsonb; end if;
    return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'file_no', p.file_no, 'name', p.name, 'phone', p.phone) order by p.name)
      from (select * from clinic_reception.patients p where p.workspace_id = p_workspace
              and (p.name ilike '%' || qtext || '%' or p.file_no = qtext or (length(qtext) >= 4 and p.phone like '%' || qtext || '%'))
             order by (p.file_no = qtext) desc, p.name limit 20) p), '[]'::jsonb);

  elsif p_action = 'list' then
    return coalesce((select jsonb_agg(clinic_reception.supply_sale_row(s.id) order by s.created_at desc)
      from (select s.* from clinic_reception.supply_sales s where s.workspace_id = p_workspace
              and case when nullif(p_payload->>'patient_id', '') is not null then s.patient_id = (p_payload->>'patient_id')::uuid
                       else clinic_reception.business_day(s.created_at) = clinic_reception.business_day(now()) end
             order by s.created_at desc limit 50) s), '[]'::jsonb);

  elsif p_action in ('sell', 'return') then
    tok := nullif(p_payload->>'token', '')::uuid;
    if tok is null then raise exception 'طلب غير صالح'; end if;
    perform 1 from clinic_reception.workspaces where id = p_workspace for update;
    select * into prev from clinic_reception.commands where workspace_id = p_workspace and actor_id = me and token = tok;
    if found then
      if prev.action <> 'supply_' || p_action or prev.payload is distinct from p_payload then raise exception 'مفتاح إعادة المحاولة مرتبط بطلب آخر'; end if;
      return prev.response;
    end if;
    if to_regprocedure('clinic_reception.shift_guard_check(uuid)') is not null then
      execute 'select clinic_reception.shift_guard_check($1)' using p_workspace; end if;
    perform clinic_finance.lock_day();

    if p_action = 'sell' then
      select * into pat from clinic_reception.patients where id = nullif(p_payload->>'patient_id', '')::uuid and workspace_id = p_workspace;
      if not found then raise exception 'اختار المريض الأول'; end if;
      -- the sale's store: the payload's, else the first line's (each line may carry its own store — 20261211800000)
      select * into loc from clinic_reception.locations
       where id = coalesce(nullif(p_payload->>'location_id', ''), case when jsonb_typeof(p_payload->'lines') = 'array' then nullif(p_payload->'lines'->0->>'location_id', '') end)::uuid
         and workspace_id = p_workspace;
      if not found or not clinic_reception.supply_sale_location_ok(p_workspace, loc.id) then raise exception 'اختار المخزن اللي هيتصرف منه'; end if;
      if coalesce((p_payload->>'patient_confirmed')::boolean, false) is not true then raise exception 'أكد إن المريض موافق على المبلغ'; end if;
      if jsonb_typeof(p_payload->'lines') <> 'array' or jsonb_array_length(p_payload->'lines') = 0 then raise exception 'ضيف صنف واحد على الأقل'; end if;
      if jsonb_array_length(p_payload->'lines') > 30 then raise exception 'أقصى عدد أصناف في البيعة الواحدة 30'; end if;
      why := nullif(trim(coalesce(p_payload->>'note', '')), '');
      if why is not null and length(why) > 300 then raise exception 'الملاحظة طويلة'; end if;
      if nullif(p_payload->>'appointment_id', '') is not null then
        select v.id into vis from clinic_reception.visits v where v.appointment_id = (p_payload->>'appointment_id')::uuid and v.workspace_id = p_workspace and v.patient_id = pat.id;
      end if;
      if to_regprocedure('clinic_reception.sync_native_links(uuid)') is not null then perform clinic_reception.sync_native_links(p_workspace); end if;
      perform clinic_reception.sync_stock(p_workspace);
      -- the invoice first (amount set at the end): NO order, NO visit — see the header
      insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description)
        values (p_workspace, pat.id, null, 'service', 0, 'بيع مستلزمات') returning * into inv;
      insert into clinic_reception.supply_sales(workspace_id, patient_id, invoice_id, visit_id, location_id, note, created_by)
        values (p_workspace, pat.id, inv.id, vis, loc.id, why, me) returning id into sid;
      for x in select e.value from jsonb_array_elements(p_payload->'lines') e loop
        select * into it from clinic_reception.items where id = nullif(x->>'item_id', '')::uuid and workspace_id = p_workspace and inventory_item_id is not null;
        if not found then raise exception 'الصنف غير متاح'; end if;
        select * into lloc from clinic_reception.locations where id = coalesce(nullif(x->>'location_id', '')::uuid, loc.id) and workspace_id = p_workspace;
        if not found or not clinic_reception.supply_sale_location_ok(p_workspace, lloc.id) then raise exception 'مخزن «%» مش من مخازن البيع', it.name; end if;
        if (it.id::text || ':' || lloc.id::text) = any(seen) then raise exception 'الصنف «%» متكرر — زوّد الكمية بدل ما تكرره', it.name; end if;
        seen := seen || (it.id::text || ':' || lloc.id::text);
        q := clinic_reception.number(x->>'quantity', 3);
        price := clinic_reception.number(x->>'sale_price');
        if q <= 0 then raise exception 'اكتب كمية «%»', it.name; end if;
        if it.sale_price <= 0 then raise exception 'الصنف «%» ملوش سعر بيع — كلّم مسؤول المخزن', it.name; end if;
        if it.sale_price <> price then raise exception 'سعر «%» اتغير (%) — افتح الشباك تاني', it.name, it.sale_price; end if;
        amt := round(q * price, 2);
        if amt <= 0 then raise exception 'قيمة «%» أقل من أصغر وحدة نقدية', it.name; end if;
        insert into clinic_reception.supply_sale_lines(sale_id, item_id, location_id, quantity, sale_price, amount) values (sid, it.id, lloc.id, q, price, amt) returning id into lid;
        c := clinic_reception.consume(p_workspace, it.id, lloc.id, q, 'sale', lid);
        update clinic_reception.supply_sale_lines set cost = c where id = lid;
        dims := jsonb_build_object('patient_id', pat.id, 'invoice_id', inv.id, 'supply_sale_id', sid, 'supply_sale_line_id', lid, 'item_id', it.id, 'location_id', lloc.id);
        -- consume() posts the FEFO cost with an order placeholder; the sale's own dimensions replace it
        update clinic_reception.journal set dimensions = dims
         where workspace_id = p_workspace and source = 'stock_cost' and source_id in (select id from clinic_reception.movements where workspace_id = p_workspace and source_id = lid);
        update public.inventory_movements set patient_invoice_ref = 'RX-' || inv.invoice_no, note = 'بيع مستلزمات من الاستقبال — ملف ' || pat.file_no
         where id in (select inventory_movement_id from clinic_reception.movements where workspace_id = p_workspace and source_id = lid);
        perform clinic_reception.post(p_workspace, 'extra_material', lid, 'بيع مستلزمات — ' || it.name, '1122', '4116', amt, dims);
        total := total + amt;
        names := names || case when names = '' then '' else '، ' end || it.name;
      end loop;
      update clinic_reception.invoices set amount = total, description = left('بيع مستلزمات — ' || names, 300) where id = inv.id;
      out := clinic_reception.supply_sale_row(sid);
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'supply_sale', sid, p_payload || jsonb_build_object('invoice_id', inv.id, 'amount', total));
      insert into clinic_reception.commands(workspace_id, actor_id, token, action, payload, response) values (p_workspace, me, tok, 'supply_sell', p_payload, out);
      return out;
    end if;

    -- return: the unpaid part only
    select * into ln from clinic_reception.supply_sale_lines where id = nullif(p_payload->>'line_id', '')::uuid for update;
    if not found then raise exception 'السطر مش موجود'; end if;
    select * into sale from clinic_reception.supply_sales where id = ln.sale_id and workspace_id = p_workspace;
    if not found then raise exception 'السطر مش موجود'; end if;
    select * into inv from clinic_reception.invoices where id = sale.invoice_id for update;
    select * into it from clinic_reception.items where id = ln.item_id;
    q := clinic_reception.number(p_payload->>'quantity', 3);
    why := trim(coalesce(p_payload->>'reason', ''));
    if length(why) not between 3 and 300 then raise exception 'اكتب سبب المرتجع'; end if;
    remaining := ln.quantity - ln.returned_qty;
    if q <= 0 or q > remaining then raise exception 'الكمية اللي ممكن ترجع من «%» %', it.name, remaining; end if;
    amt := case when q = remaining then ln.amount - ln.returned_amount else round(q * ln.sale_price, 2) end;
    if amt > clinic_reception.due(inv.id) then
      raise exception 'الفاتورة اتدفع منها — المرتجع هنا للجزء اللي لسه متدفعش بس (الباقي عليها %). المرتجع بعد الدفع بيتعمل بطلب مرتجع للحسابات', clinic_reception.due(inv.id);
    end if;
    perform clinic_reception.sync_stock(p_workspace);
    rid := gen_random_uuid();
    dims := jsonb_build_object('patient_id', sale.patient_id, 'invoice_id', inv.id, 'supply_sale_id', sale.id, 'supply_sale_line_id', ln.id,
                               'supply_sale_return_id', rid, 'item_id', ln.item_id, 'location_id', coalesce(ln.location_id, sale.location_id));
    need := q;
    -- back to the same lots, in the reverse of consume()'s FEFO order (the last lot taken comes back first)
    for m in select x.lot_id, x.unit_cost, -sum(x.quantity) as net from clinic_reception.movements x join clinic_reception.lots lot on lot.id = x.lot_id
              where x.workspace_id = p_workspace and x.source_id = ln.id and x.kind = 'sale'
              group by x.lot_id, x.unit_cost, lot.expiry_date, lot.received_at having -sum(x.quantity) > 0
              order by lot.expiry_date desc nulls first, lot.received_at desc, x.lot_id desc loop
      take := least(need, m.net);
      insert into clinic_reception.movements(workspace_id, item_id, location_id, lot_id, kind, quantity, unit_cost, sale_price, source_id, actor_id)
        values (p_workspace, ln.item_id, coalesce(ln.location_id, sale.location_id), m.lot_id, 'sale', take, m.unit_cost, ln.sale_price, ln.id, public.my_admin_id()) returning id into mv;
      perform clinic_reception.post(p_workspace, 'supply_stock_return', mv, 'مرتجع بيع مستلزمات (تكلفة) — ' || it.name, '1131', '5121', round(take * m.unit_cost, 2), dims);
      update public.inventory_movements set patient_invoice_ref = 'RX-' || inv.invoice_no, note = 'مرتجع بيع مستلزمات من الاستقبال — ' || why
       where id = (select inventory_movement_id from clinic_reception.movements where id = mv);
      rcost := rcost + round(take * m.unit_cost, 2);
      need := need - take;
      exit when need = 0;
    end loop;
    if need > 0 then raise exception 'تعذر قراءة حركة الصرف الأصلية للصنف'; end if;
    perform clinic_reception.post(p_workspace, 'supply_sale_return', rid, 'مرتجع بيع مستلزمات — ' || it.name, '4116', '1122', amt, dims);
    update clinic_reception.invoices set amount = amount - amt where id = inv.id;
    update clinic_reception.supply_sale_lines set returned_qty = returned_qty + q, returned_amount = returned_amount + amt, returned_cost = returned_cost + rcost where id = ln.id;
    insert into clinic_reception.supply_sale_returns(id, line_id, quantity, amount, cost, reason, created_by) values (rid, ln.id, q, amt, rcost, why, me);
    out := clinic_reception.supply_sale_row(sale.id);
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'supply_sale_return', rid, p_payload || jsonb_build_object('amount', amt, 'cost', rcost));
    insert into clinic_reception.commands(workspace_id, actor_id, token, action, payload, response) values (p_workspace, me, tok, 'supply_return', p_payload, out);
    return out;
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_supply_sale(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_supply_sale(uuid, text, jsonb) to authenticated;
notify pgrst, 'reload schema';

commit;
