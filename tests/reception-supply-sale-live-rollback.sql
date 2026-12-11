-- Live dry-run of 20261211600000_reception_supply_sale — ONE transaction ending in ROLLBACK (no invoice, stock, posting or patient stays).
-- After the body, acting as Mazen (reception; role stays postgres): context lists the supplies-map stores and items with stock; a TEST
-- patient made inside this transaction (no real patient record is read or used) buys 2 pieces of an item with stock at a supplies-map
-- store → one invoice with no order / no visit, the store balance goes down by 2, every posting has no order / provider / department and
-- reached clinic_finance; the same token answers the same sale; «إرجاع» of 1 piece (unpaid) puts 1 back and reduces the invoice;
-- dept_net_month still runs. If Mazen has no open cash shift right now, the (unrelated, already live) shift guard is stubbed inside
-- this transaction and the output says so. Output: one table + «999 all checks». Ids (8 chars) / quantities / amounts only.
begin;
set local statement_timeout = '180s';
create temp table ss_res(n serial, chk text, ok boolean, detail text) on commit drop;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.supply_sales') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.consume(uuid,uuid,uuid,numeric,text,uuid)') is null
     or to_regprocedure('clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null
     or to_regclass('clinic_reception.consume_locations') is null
     or to_regprocedure('clinic_reception.admin_name(uuid)') is null
     or to_regprocedure('clinic_finance.dept_net_month(date,uuid)') is null
  then raise exception 'طبّق ملفات المستلزمات (20261125200000) والفروع (20261210110000) الأول'; end if;
end $$;

create table clinic_reception.supply_sales(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  patient_id uuid not null references clinic_reception.patients(id),
  invoice_id uuid not null unique references clinic_reception.invoices(id),
  visit_id uuid references clinic_reception.visits(id),          -- reference only (the patient's visit at the time, if any)
  location_id uuid not null references clinic_reception.locations(id),
  note text,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now());
create index supply_sales_patient on clinic_reception.supply_sales(workspace_id, patient_id, created_at);
create table clinic_reception.supply_sale_lines(
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references clinic_reception.supply_sales(id),
  item_id uuid not null references clinic_reception.items(id),
  quantity numeric(14,3) not null check (quantity > 0),
  sale_price numeric(14,2) not null check (sale_price > 0),
  amount numeric(14,2) not null check (amount > 0),
  cost numeric(14,2) not null default 0,
  returned_qty numeric(14,3) not null default 0 check (returned_qty >= 0),
  returned_amount numeric(14,2) not null default 0,
  returned_cost numeric(14,2) not null default 0,
  check (returned_qty <= quantity));
create index supply_sale_lines_sale on clinic_reception.supply_sale_lines(sale_id);
create table clinic_reception.supply_sale_returns(
  id uuid primary key default gen_random_uuid(),
  line_id uuid not null references clinic_reception.supply_sale_lines(id),
  quantity numeric(14,3) not null check (quantity > 0),
  amount numeric(14,2) not null,
  cost numeric(14,2) not null,
  reason text not null,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now());
alter table clinic_reception.supply_sales enable row level security;
alter table clinic_reception.supply_sale_lines enable row level security;
alter table clinic_reception.supply_sale_returns enable row level security;
revoke all on clinic_reception.supply_sales, clinic_reception.supply_sale_lines, clinic_reception.supply_sale_returns from public, anon, authenticated;

-- net stock cost of a supply-sale invoice (0 for every other invoice)
create function clinic_reception.supply_sale_cost(p_invoice uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select sum(l.cost - l.returned_cost) from clinic_reception.supply_sales s
                     join clinic_reception.supply_sale_lines l on l.sale_id = s.id where s.invoice_id = p_invoice), 0)
$$;
revoke all on function clinic_reception.supply_sale_cost(uuid) from public, anon, authenticated;

-- a store reception may sell from: the stores of the supplies map (any section); every mapped store while the map is empty
create function clinic_reception.supply_sale_location_ok(p_workspace uuid, p_location uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.locations l where l.id = p_location and l.workspace_id = p_workspace and l.inventory_location_id is not null)
     and (not exists (select 1 from clinic_reception.consume_locations where workspace_id = p_workspace)
          or exists (select 1 from clinic_reception.consume_locations where workspace_id = p_workspace and location_id = p_location))
$$;
revoke all on function clinic_reception.supply_sale_location_ok(uuid, uuid) from public, anon, authenticated;

create function clinic_reception.supply_sale_row(p_sale uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', s.id, 'created_at', s.created_at, 'by', clinic_reception.admin_name(s.created_by),
    'patient_id', s.patient_id, 'file_no', p.file_no, 'patient', p.name,
    'invoice_id', i.id, 'invoice_no', i.invoice_no, 'amount', i.amount, 'due', clinic_reception.due(i.id),
    'location', l.name, 'note', s.note,
    'lines', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'item_id', x.item_id, 'item', it.name, 'unit', it.unit,
        'quantity', x.quantity, 'sale_price', x.sale_price, 'amount', x.amount, 'returned_qty', x.returned_qty,
        'returned_amount', x.returned_amount) order by it.name)
      from clinic_reception.supply_sale_lines x join clinic_reception.items it on it.id = x.item_id where x.sale_id = s.id), '[]'::jsonb))
  from clinic_reception.supply_sales s join clinic_reception.patients p on p.id = s.patient_id
  join clinic_reception.invoices i on i.id = s.invoice_id join clinic_reception.locations l on l.id = s.location_id
  where s.id = p_sale
$$;
revoke all on function clinic_reception.supply_sale_row(uuid) from public, anon, authenticated;

create function public.clinic_reception_supply_sale(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; ws clinic_reception.workspaces%rowtype; prev clinic_reception.commands%rowtype; tok uuid; out jsonb;
  pat clinic_reception.patients%rowtype; loc clinic_reception.locations%rowtype; inv clinic_reception.invoices%rowtype;
  it clinic_reception.items%rowtype; ln clinic_reception.supply_sale_lines%rowtype; sale clinic_reception.supply_sales%rowtype;
  x jsonb; q numeric; price numeric; amt numeric; total numeric := 0; c numeric; sid uuid; lid uuid; rid uuid; vis uuid; names text := '';
  dims jsonb; seen uuid[] := '{}'; why text; remaining numeric; need numeric; take numeric; m record; mv uuid; rcost numeric := 0;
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
      select * into loc from clinic_reception.locations where id = nullif(p_payload->>'location_id', '')::uuid and workspace_id = p_workspace;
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
        if it.id = any(seen) then raise exception 'الصنف «%» متكرر — زوّد الكمية بدل ما تكرره', it.name; end if;
        seen := seen || it.id;
        q := clinic_reception.number(x->>'quantity', 3);
        price := clinic_reception.number(x->>'sale_price');
        if q <= 0 then raise exception 'اكتب كمية «%»', it.name; end if;
        if it.sale_price <= 0 then raise exception 'الصنف «%» ملوش سعر بيع — كلّم مسؤول المخزن', it.name; end if;
        if it.sale_price <> price then raise exception 'سعر «%» اتغير (%) — افتح الشباك تاني', it.name, it.sale_price; end if;
        amt := round(q * price, 2);
        if amt <= 0 then raise exception 'قيمة «%» أقل من أصغر وحدة نقدية', it.name; end if;
        insert into clinic_reception.supply_sale_lines(sale_id, item_id, quantity, sale_price, amount) values (sid, it.id, q, price, amt) returning id into lid;
        c := clinic_reception.consume(p_workspace, it.id, loc.id, q, 'sale', lid);
        update clinic_reception.supply_sale_lines set cost = c where id = lid;
        dims := jsonb_build_object('patient_id', pat.id, 'invoice_id', inv.id, 'supply_sale_id', sid, 'supply_sale_line_id', lid, 'item_id', it.id, 'location_id', loc.id);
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
                               'supply_sale_return_id', rid, 'item_id', ln.item_id, 'location_id', sale.location_id);
    need := q;
    -- back to the same lots, in the reverse of consume()'s FEFO order (the last lot taken comes back first)
    for m in select x.lot_id, x.unit_cost, -sum(x.quantity) as net from clinic_reception.movements x join clinic_reception.lots lot on lot.id = x.lot_id
              where x.workspace_id = p_workspace and x.source_id = ln.id and x.kind = 'sale'
              group by x.lot_id, x.unit_cost, lot.expiry_date, lot.received_at having -sum(x.quantity) > 0
              order by lot.expiry_date desc nulls first, lot.received_at desc, x.lot_id desc loop
      take := least(need, m.net);
      insert into clinic_reception.movements(workspace_id, item_id, location_id, lot_id, kind, quantity, unit_cost, sale_price, source_id, actor_id)
        values (p_workspace, ln.item_id, sale.location_id, m.lot_id, 'sale', take, m.unit_cost, ln.sale_price, ln.id, public.my_admin_id()) returning id into mv;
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

-- 4) dept_net_month: the reception row's supplies include supply-sale cost (pro-rata to the collected part, like order supplies)
create table clinic_finance.supply_sale_saved_defs(name text primary key, def text not null);
alter table clinic_finance.supply_sale_saved_defs enable row level security;
revoke all on clinic_finance.supply_sale_saved_defs from public, anon, authenticated;
insert into clinic_finance.supply_sale_saved_defs values ('dept_net_month', pg_get_functiondef('clinic_finance.dept_net_month(date,uuid)'::regprocedure));
do $$
declare d text := (select def from clinic_finance.supply_sale_saved_defs where name = 'dept_net_month'); n int;
  a text := $x$coalesce(sum(least(al.amount / nullif(i.amount, 0), 1) * c.supplies), 0)$x$;
  b text := $x$coalesce(sum(least(al.amount / nullif(i.amount, 0), 1) * (c.supplies + clinic_reception.supply_sale_cost(i.id))), 0)$x$;
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في dept_net_month اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a, b);
end $$;
revoke all on function clinic_finance.dept_net_month(date, uuid) from public, anon, authenticated;
notify pgrst, 'reload schema';
-- <<< body <<<

do $t$
declare mazen constant uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; ws uuid; g jsonb; stubbed boolean := false; ctx jsonb;
  pat uuid; loc uuid; inv_loc uuid; it record; r jsonb; r2 jsonb; r3 jsonb; b0 numeric; b1 numeric; b2 numeric; k int; err text; tok uuid := gen_random_uuid();
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into me from public.admins where user_id = mazen;
  -- a TEST patient inside this transaction (rolled back)
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'DRYRUN-SS-1', 'مريض تجربة بيع مستلزمات', '', me) returning id into pat;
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
  insert into ss_res(chk, ok, detail) values ('01 context as reception', jsonb_array_length(ctx->'locations') > 0 and jsonb_array_length(ctx->'items') > 0,
    jsonb_array_length(ctx->'locations') || ' stores / ' || jsonb_array_length(ctx->'items') || ' items with stock');
  insert into ss_res(chk, ok, detail) values ('02 patient search', jsonb_array_length(public.clinic_reception_supply_sale(ws, 'patients', '{"q":"DRYRUN-SS-1"}')) = 1, 'test patient found by file no');
  -- an item with ≥ 3 pieces (unexpired) in a listed store
  select (l->>'id')::uuid into loc from jsonb_array_elements(ctx->'locations') l
   where exists (select 1 from jsonb_array_elements(ctx->'items') i where coalesce((i->'stock'->>(l->>'id'))::numeric, 0) >= 3) limit 1;
  select inventory_location_id into inv_loc from clinic_reception.locations where id = loc;
  select (i->>'id')::uuid id, (i->>'sale_price')::numeric price, ri.inventory_item_id inv into it from jsonb_array_elements(ctx->'items') i
    join clinic_reception.items ri on ri.id = (i->>'id')::uuid
   where coalesce((i->'stock'->>loc::text)::numeric, 0) >= 3
     and (select coalesce(sum(m.quantity), 0) from clinic_reception.movements m join clinic_reception.lots lt on lt.id = m.lot_id
           where m.item_id = ri.id and m.location_id = loc and (lt.expiry_date is null or lt.expiry_date >= current_date)) >= 3
   order by i->>'name' limit 1;
  insert into ss_res(chk, ok, detail) values ('03 fixture item', it.id is not null, left(coalesce(it.id::text, 'none'), 8) || ' @ ' || left(coalesce(loc::text, '-'), 8) || ' price ' || coalesce(it.price::text, '?'));
  b0 := public.inventory_location_balance(inv_loc, it.inv);
  begin
    r := public.clinic_reception_supply_sale(ws, 'sell', jsonb_build_object('token', tok, 'patient_id', pat, 'location_id', loc, 'patient_confirmed', true,
           'lines', jsonb_build_array(jsonb_build_object('item_id', it.id, 'quantity', '2', 'sale_price', it.price::text))));
  exception when others then err := sqlerrm; end;
  insert into ss_res(chk, ok, detail) values ('04 sell 2 pieces', r is not null and (r->>'amount')::numeric = round(2 * it.price, 2), coalesce(err, 'invoice ' || (r->>'invoice_no') || ' amount ' || (r->>'amount')));
  select count(*) into k from clinic_reception.invoices where id = (r->>'invoice_id')::uuid and visit_id is null and order_id is null and patient_id = pat;
  insert into ss_res(chk, ok, detail) values ('05 one invoice, no order / no visit', k = 1, k::text);
  b1 := public.inventory_location_balance(inv_loc, it.inv);
  insert into ss_res(chk, ok, detail) values ('06 store balance −2', b0 - b1 = 2, b0 || ' -> ' || b1);
  select count(*) into k from clinic_reception.journal j where j.workspace_id = ws and j.dimensions->>'invoice_id' = r->>'invoice_id'
    and (j.dimensions ? 'order_id' or j.dimensions ? 'provider_id' or j.dimensions ? 'department' or j.finance_entry_id is null);
  insert into ss_res(chk, ok, detail) values ('07 postings clean and in clinic_finance', k = 0 and exists (select 1 from clinic_reception.journal j where j.dimensions->>'invoice_id' = r->>'invoice_id' and j.source = 'extra_material'), k || ' bad rows');
  r2 := public.clinic_reception_supply_sale(ws, 'sell', jsonb_build_object('token', tok, 'patient_id', pat, 'location_id', loc, 'patient_confirmed', true,
          'lines', jsonb_build_array(jsonb_build_object('item_id', it.id, 'quantity', '2', 'sale_price', it.price::text))));
  insert into ss_res(chk, ok, detail) values ('08 same token → same sale', r2->>'id' = r->>'id', left(r->>'id', 8));
  err := null;
  begin
    r3 := public.clinic_reception_supply_sale(ws, 'return', jsonb_build_object('token', gen_random_uuid(), 'line_id', r->'lines'->0->>'id', 'quantity', '1', 'reason', 'تجربة مرتجع'));
  exception when others then err := sqlerrm; end;
  b2 := public.inventory_location_balance(inv_loc, it.inv);
  insert into ss_res(chk, ok, detail) values ('09 return 1 (unpaid)', r3 is not null and b2 - b1 = 1 and (r3->>'amount')::numeric = round(2 * it.price, 2) - round(it.price, 2),
    coalesce(err, 'balance ' || b1 || ' -> ' || b2 || ', invoice ' || (r3->>'amount')));
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  err := null;
  begin perform * from clinic_finance.dept_net_month(current_date); exception when others then err := sqlerrm; end;
  insert into ss_res(chk, ok, detail) values ('10 dept_net_month runs', err is null, coalesce(err, 'ok'));
  insert into ss_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from ss_res;
end $t$;
select chk, ok, detail from ss_res order by n;
rollback;
