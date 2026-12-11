-- Live dry-run of 20261211800000_reception_sale_stores — ONE transaction ending in ROLLBACK (no invoice, stock, posting, file or
-- store mark stays). After the body:
--   * the sale stores are seeded with exactly the stores selling was allowed from before;
--   * as Mazen (reception): context works and says he is not stores admin; «مخازن البيع» (stores / set_stores) refused;
--   * as a super_admin (role read from public.admins, no change to it): stores lists the inventory stores, set_stores adds one more
--     store with stock (inside this transaction);
--   * quick file as Mazen: a TEST archive patient made inside this transaction (no real patient record is read or used) is attached
--     to reception with the usual 'patient_attach' command;
--   * as Mazen: ONE sale with lines from TWO sale stores → one invoice with no order / no visit, each store balance goes down by its
--     own line, the postings carry each line's store and reached clinic_finance; «إرجاع» of 1 piece goes back to that line's store.
-- If Mazen has no open cash shift right now, the (unrelated, already live) shift guard is stubbed inside this transaction and the
-- output says so. Output: one table + «999 all checks». Ids (8 chars) / quantities / amounts only.
begin;
set local statement_timeout = '180s';
create temp table ss_res(n serial, chk text, ok boolean, detail text) on commit drop;

-- >>> body >>>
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
-- <<< body <<<

do $t$
declare mazen constant uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; boss uuid; me uuid; ws uuid; g jsonb; stubbed boolean := false; ctx jsonb;
  seeded int; before_ok int; stores jsonb; extra uuid; arch uuid; pat uuid; la uuid; lb uuid; ia record; ib record; r jsonb; r3 jsonb;
  a0 numeric; a1 numeric; b0 numeric; b1 numeric; b2 numeric; k int; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into me from public.admins where user_id = mazen;
  select user_id into boss from public.admins where role = 'super_admin' and active order by created_at limit 1;
  select count(*) into seeded from clinic_reception.sale_locations where workspace_id = ws;
  -- the old rule, re-evaluated from the saved body's logic (supplies map, or every inventory store while the map is empty)
  select count(*) into before_ok from clinic_reception.locations l where l.workspace_id = ws and l.inventory_location_id is not null
     and (not exists (select 1 from clinic_reception.consume_locations where workspace_id = ws)
          or exists (select 1 from clinic_reception.consume_locations c where c.workspace_id = ws and c.location_id = l.id));
  insert into ss_res(chk, ok, detail) values ('01 seeded = stores allowed before', seeded = before_ok and seeded > 0, seeded || ' / ' || before_ok);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  if to_regprocedure('clinic_reception.shift_guard_state()') is not null then
    g := clinic_reception.shift_guard_state();
    if coalesce((g->>'locked')::boolean, false) then
      execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $f$ begin return; end $f$';
      stubbed := true;
    end if;
  end if;
  insert into ss_res(chk, ok, detail) values ('00 shift guard (unrelated)', true, case when stubbed then 'stubbed (Mazen had no open shift)' else 'open shift' end);
  ctx := public.clinic_reception_supply_sale(ws, 'context', '{}');
  insert into ss_res(chk, ok, detail) values ('02 context as reception', jsonb_array_length(ctx->'locations') = seeded and (ctx->>'stores_admin')::boolean is false,
    jsonb_array_length(ctx->'locations') || ' stores, stores_admin ' || (ctx->>'stores_admin'));
  err := null; begin perform public.clinic_reception_supply_sale(ws, 'stores', '{}'); exception when others then err := sqlerrm; end;
  insert into ss_res(chk, ok, detail) values ('03 reception cannot list sale stores', err like '%للإدارة بس%', coalesce(err, 'NOT refused'));
  err := null; begin perform public.clinic_reception_supply_sale(ws, 'set_stores', '{"location_ids":[]}'); exception when others then err := sqlerrm; end;
  insert into ss_res(chk, ok, detail) values ('04 reception cannot set sale stores', err like '%للإدارة بس%', coalesce(err, 'NOT refused'));
  -- as the super_admin: list, then add one more inventory store that has a priced item with ≥ 2 unexpired pieces
  perform set_config('request.jwt.claims', jsonb_build_object('sub', boss, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', boss::text, true);
  err := null; begin stores := public.clinic_reception_supply_sale(ws, 'stores', '{}'); exception when others then err := sqlerrm; end;
  insert into ss_res(chk, ok, detail) values ('05 super_admin lists sale stores', stores is not null and (select count(*) from jsonb_array_elements(stores) s where (s->>'sellable')::boolean) = seeded,
    coalesce(err, jsonb_array_length(stores) || ' stores, ' || (select count(*) from jsonb_array_elements(stores) s where (s->>'sellable')::boolean) || ' sellable'));
  select (s->>'id')::uuid into extra from jsonb_array_elements(stores) s
   where not (s->>'sellable')::boolean and exists (
     select 1 from clinic_reception.items i join clinic_reception.locations l on l.id = (s->>'id')::uuid
      where i.workspace_id = ws and i.sale_price > 0 and i.inventory_item_id is not null
        and (select coalesce(sum(m.quantity), 0) from clinic_reception.movements m join clinic_reception.lots lt on lt.id = m.lot_id
              where m.item_id = i.id and m.location_id = l.id and (lt.expiry_date is null or lt.expiry_date >= current_date)) >= 2)
   order by s->>'name' limit 1;
  if extra is not null then
    err := null; begin
      stores := public.clinic_reception_supply_sale(ws, 'set_stores', jsonb_build_object('location_ids',
        (select jsonb_agg(s->'id') from jsonb_array_elements(stores) s where (s->>'sellable')::boolean) || jsonb_build_array(extra)));
    exception when others then err := sqlerrm; end;
  end if;
  insert into ss_res(chk, ok, detail) values ('06 super_admin marks one more store', extra is null or (err is null and (select count(*) from jsonb_array_elements(stores) s where (s->>'sellable')::boolean) = seeded + 1),
    coalesce(err, case when extra is null then 'no other store with stock — skipped' else left(extra::text, 8) || ' marked' end));
  -- back to Mazen: quick file (TEST archive patient inside this transaction) → patient_attach
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  err := null; begin
    -- a made-up mobile number, only inside this rolled-back transaction (nothing is sent to it)
    insert into public.patients(full_name, phone, age, created_by) values ('مريض تجربة بيع فوري', '010' || lpad((floor(random() * 1e8))::int::text, 8, '0'), 30, me) returning id into arch;
    r := public.clinic_reception_command(ws, 'patient_attach', jsonb_build_object('patient_id', arch, 'phone', (select phone from public.patients where id = arch)), gen_random_uuid());
    pat := (r->>'id')::uuid;
  exception when others then err := sqlerrm; end;
  insert into ss_res(chk, ok, detail) values ('07 quick file attached as reception', pat is not null and exists (select 1 from clinic_reception.patients where id = pat and patient_id = arch),
    coalesce(err, left(coalesce(pat::text, 'none'), 8)));
  if pat is null then
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'DRYRUN-SS-2', 'مريض تجربة بيع فوري', '', me) returning id into pat;
  end if;
  ctx := public.clinic_reception_supply_sale(ws, 'context', '{}');
  -- two different sale stores, each with an item of ≥ 2 unexpired pieces (the same item may be used in both)
  select (l->>'id')::uuid into la from jsonb_array_elements(ctx->'locations') l
   where exists (select 1 from jsonb_array_elements(ctx->'items') i join clinic_reception.items ri on ri.id = (i->>'id')::uuid
                  where (select coalesce(sum(m.quantity), 0) from clinic_reception.movements m join clinic_reception.lots lt on lt.id = m.lot_id
                          where m.item_id = ri.id and m.location_id = (l->>'id')::uuid and (lt.expiry_date is null or lt.expiry_date >= current_date)) >= 2)
   order by l->>'name' limit 1;
  select (l->>'id')::uuid into lb from jsonb_array_elements(ctx->'locations') l
   where (l->>'id')::uuid <> la and exists (select 1 from jsonb_array_elements(ctx->'items') i join clinic_reception.items ri on ri.id = (i->>'id')::uuid
                  where (select coalesce(sum(m.quantity), 0) from clinic_reception.movements m join clinic_reception.lots lt on lt.id = m.lot_id
                          where m.item_id = ri.id and m.location_id = (l->>'id')::uuid and (lt.expiry_date is null or lt.expiry_date >= current_date)) >= 2)
   order by l->>'name' limit 1;
  select (i->>'id')::uuid id, (i->>'sale_price')::numeric price, ri.inventory_item_id inv, (select inventory_location_id from clinic_reception.locations where id = la) invloc into ia
    from jsonb_array_elements(ctx->'items') i join clinic_reception.items ri on ri.id = (i->>'id')::uuid
   where (select coalesce(sum(m.quantity), 0) from clinic_reception.movements m join clinic_reception.lots lt on lt.id = m.lot_id
           where m.item_id = ri.id and m.location_id = la and (lt.expiry_date is null or lt.expiry_date >= current_date)) >= 2 order by i->>'name' limit 1;
  select (i->>'id')::uuid id, (i->>'sale_price')::numeric price, ri.inventory_item_id inv, (select inventory_location_id from clinic_reception.locations where id = lb) invloc into ib
    from jsonb_array_elements(ctx->'items') i join clinic_reception.items ri on ri.id = (i->>'id')::uuid
   where (select coalesce(sum(m.quantity), 0) from clinic_reception.movements m join clinic_reception.lots lt on lt.id = m.lot_id
           where m.item_id = ri.id and m.location_id = lb and (lt.expiry_date is null or lt.expiry_date >= current_date)) >= 2 order by i->>'name' limit 1;
  insert into ss_res(chk, ok, detail) values ('08 fixture: two sale stores with stock', ia.id is not null and ib.id is not null,
    left(coalesce(la::text, '-'), 8) || ' / ' || left(coalesce(lb::text, '-'), 8));
  if ia.id is not null and ib.id is not null then
    a0 := public.inventory_location_balance(ia.invloc, ia.inv); b0 := public.inventory_location_balance(ib.invloc, ib.inv);
    err := null; begin
      r := public.clinic_reception_supply_sale(ws, 'sell', jsonb_build_object('token', gen_random_uuid(), 'patient_id', pat, 'patient_confirmed', true,
             'lines', jsonb_build_array(jsonb_build_object('item_id', ia.id, 'location_id', la, 'quantity', '1', 'sale_price', ia.price::text),
                                        jsonb_build_object('item_id', ib.id, 'location_id', lb, 'quantity', '2', 'sale_price', ib.price::text))));
    exception when others then err := sqlerrm; r := null; end;
    insert into ss_res(chk, ok, detail) values ('09 one sale from two stores', r is not null and (r->>'amount')::numeric = round(ia.price, 2) + round(2 * ib.price, 2),
      coalesce(err, 'invoice ' || (r->>'invoice_no') || ' amount ' || (r->>'amount')));
    select count(*) into k from clinic_reception.invoices where id = (r->>'invoice_id')::uuid and visit_id is null and order_id is null and patient_id = pat;
    insert into ss_res(chk, ok, detail) values ('10 one invoice, no order / no visit', k = 1, k::text);
    a1 := public.inventory_location_balance(ia.invloc, ia.inv); b1 := public.inventory_location_balance(ib.invloc, ib.inv);
    insert into ss_res(chk, ok, detail) values ('11 each store −its line', (ia.inv = ib.inv and ia.invloc = ib.invloc and a0 - a1 = 3) or (not (ia.inv = ib.inv and ia.invloc = ib.invloc) and a0 - a1 = 1 and b0 - b1 = 2),
      a0 || '->' || a1 || ' / ' || b0 || '->' || b1);
    select count(*) into k from clinic_reception.journal j where j.workspace_id = ws and j.dimensions->>'invoice_id' = r->>'invoice_id'
      and (j.dimensions ? 'order_id' or j.dimensions ? 'provider_id' or j.dimensions ? 'department' or j.finance_entry_id is null
           or j.dimensions->>'location_id' <> (select coalesce(x.location_id, s.location_id)::text from clinic_reception.supply_sale_lines x join clinic_reception.supply_sales s on s.id = x.sale_id where x.id = (j.dimensions->>'supply_sale_line_id')::uuid));
    insert into ss_res(chk, ok, detail) values ('12 postings clean, per-line store, in clinic_finance', k = 0, k || ' bad rows');
    err := null; begin
      r3 := public.clinic_reception_supply_sale(ws, 'return', jsonb_build_object('token', gen_random_uuid(),
              'line_id', (select l->>'id' from jsonb_array_elements(r->'lines') l where (l->>'location_id')::uuid = lb limit 1), 'quantity', '1', 'reason', 'تجربة مرتجع'));
    exception when others then err := sqlerrm; end;
    b2 := public.inventory_location_balance(ib.invloc, ib.inv);
    insert into ss_res(chk, ok, detail) values ('13 return 1 → back to that line''s store', r3 is not null and b2 - b1 = 1, coalesce(err, b1 || ' -> ' || b2));
  end if;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  insert into ss_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from ss_res;
end $t$;
select chk, ok, detail from ss_res order by n;
rollback;
