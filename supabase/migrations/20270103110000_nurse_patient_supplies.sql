-- «مستلزمات المريض»: a nurse records what she used for a patient on the spot, and reception confirms every line before it reaches the bill
-- (staff request 63 point 6; approved by the medical director, question 158, and by nursing, question 1050; owner 2027-01-01 «سونو الممرضة تسجل مستلزمات المريض فورا، ماشي»).
-- SWITCH: clinic_reception.nurse_supplies_on() — FALSE at apply. While false nobody can record a line, and every other screen and figure stays as it is.
-- What was there already and stays: the supplies recorded WITH a service («تنفيذ وتسجيل المستلزمات»), «مستلزمات الزيارة» of reception, «صرف مستلزم إضافي» for who may collect,
--   and the warning before «إنهاء الزيارة». Missing was: a nurse could add nothing outside the moment of executing the service.
-- One function, public.nurse_supplies(workspace, action, p):
--   nursing   'state' {} on or off · 'context' {appointment_id} the services, stores, shelves and lines of one open visit, never a price · 'save' {token, appointment_id, order_id,
--             location_id, lines: [{item_id, quantity}], again} · 'undo' {id, quantity?} while reception has not answered yet
--   reception 'waiting' {visit_id | appointment_id} every line with its price · 'confirm' {visit_id, lines: [{id, amount, again, free, order_id?}]} · 'refuse' {id, reason} · 'park' {id}
--   follow-up 'parked' {} · 'settle' {id, note}  (head nursing, the managers and the financial manager)
-- Money and stock: a saved line moves NOTHING, it only holds the quantity (the shelf shown to the next nurse is less by it). The confirmation calls the existing «add» of
--   public.clinic_reception_visit_supplies: one stock movement, one cost entry, one revenue entry (1122 / 4116) on the invoice of that service, in one transaction. So the stock falls once
--   and the amount is the one reception saw: the answer is refused when the price changed meanwhile, and a second press finds the line already added.
-- Never charged twice: clinic_reception.nurse_supply_seen() lists the same item already recorded in the visit by ANY way (with the service, «مستلزمات الزيارة», «صرف مستلزم إضافي»,
--   «بيع مستلزمات», another nurse's line). The nurse is asked first, and reception cannot add the line without saying it is another quantity.
-- No sale price: the line is 'no_price' and says so to both. Reception either gives it out without an amount and says so herself (only where the existing rule lets the item out free),
--   or parks it; a parked line stays in «أصناف بلا سعر» until someone writes what was done. Nothing is dropped silently.
-- «إنهاء الزيارة» is refused while a line waits for an answer (trigger on visits, whatever way the visit is closed; the lines decide, not the switch).
--   With «التسجيل عند إنهاء الزيارة» on, a confirmed line of a service that posts at the close is added in that same close.
-- «استهلاك أمس» (visit_usage_full) counted only 'included' movements, so a service whose supplies were billed looked unrecorded and could be taken from the stock again: with the switch on
--   it counts both, and an item already billed on that service is refused there. Patched only from the text it has now (md5).
-- Rollback: supabase/rollbacks/20270103110000_nurse_patient_supplies.rollback.sql (refuses while a line waits) — live dry-run: tests/nurse-patient-supplies-live-rollback.sql
-- The helpers are closed to everybody by the one «revoke … from public, anon, authenticated» below:
-- grant-decision: clinic_reception.nurse_supply_kind
-- grant-decision: clinic_reception.nurse_supply_seen
-- grant-decision: clinic_reception.nurse_supply_free
-- grant-decision: clinic_reception.nurse_supply_post
-- grant-decision: clinic_reception.nurse_supplies_at_close
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.nurse_supplies') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_visit_supplies(uuid,text,jsonb)') is null or to_regprocedure('clinic_reception.supply_price_missing(uuid,uuid)') is null
     or to_regprocedure('clinic_reception.performer_scope(uuid)') is null or to_regclass('clinic_reception.order_done') is null or to_regclass('clinic_reception.supply_sale_lines') is null
    then raise exception 'مكونات المستلزمات غير موجودة'; end if;
  if md5(pg_get_functiondef('clinic_reception.visit_supplies_before_money_scope(uuid,text,jsonb)'::regprocedure)) <> 'd6a6ee8401280f1db975856764ac51b9'
     or md5(pg_get_functiondef('clinic_reception.visit_usage_full(uuid,text,jsonb)'::regprocedure)) <> 'd12109fcf1ee46fe28c59df84ef2a1ee' then
    raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;

create function clinic_reception.nurse_supplies_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;

create table clinic_reception.nurse_supplies(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  visit_id uuid not null references clinic_reception.visits(id) on delete cascade,
  order_id uuid not null references clinic_reception.orders(id) on delete cascade,
  item_id uuid not null references clinic_reception.items(id), location_id uuid not null references clinic_reception.locations(id),
  quantity numeric(14,3) not null check (quantity > 0),
  again boolean not null default false,                -- she was told the item is already recorded and said this is another quantity
  token uuid not null, line_no int not null,
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  -- waiting → added | confirmed (added at «إنهاء الزيارة») | refused | withdrawn by nursing | parked (no sale price) → settled
  status text not null default 'waiting' check (status in ('waiting', 'confirmed', 'added', 'refused', 'withdrawn', 'parked', 'settled')),
  unit_price numeric(14,2), amount numeric(14,2), add_id uuid,
  decided_by uuid references public.admins(id), decided_at timestamptz, note text check (length(note) <= 250),
  settled_by uuid references public.admins(id), settled_at timestamptz,
  unique (created_by, token, line_no),
  check ((status = 'waiting') = (decided_by is null)), check (status <> 'added' or add_id is not null));
create index nurse_supplies_visit on clinic_reception.nurse_supplies(visit_id);
create index nurse_supplies_open on clinic_reception.nurse_supplies(location_id, item_id) where status in ('waiting', 'confirmed');
create index nurse_supplies_parked on clinic_reception.nurse_supplies(created_at) where status = 'parked';
alter table clinic_reception.nurse_supplies enable row level security;
revoke all on clinic_reception.nurse_supplies from public, anon, authenticated;

-- what this item is on this service: patient (at its sale price) · included (in the price of the service) · no_price (reception may give it out free) · no_price_stop (it may not go out before it has a price)
create function clinic_reception.nurse_supply_kind(p_order uuid, p_item uuid) returns text
language plpgsql security definer set search_path = pg_catalog, public as $$
declare svc uuid; snap jsonb; bill boolean; incl boolean; p numeric; was text := current_setting('clinic_reception.supply_order', true);
begin
  select o.service_id, o.snapshot into svc, snap from clinic_reception.orders o where o.id = p_order;
  select coalesce(i.sale_price, 0) into p from clinic_reception.items i where i.id = p_item;
  perform set_config('clinic_reception.supply_order', p_order::text, true);
  bill := clinic_reception.item_billable(svc, p_item);
  incl := clinic_reception.supplies_included(svc);
  perform set_config('clinic_reception.supply_order', coalesce(was, ''), true);
  if clinic_reception.supply_price_missing(svc, p_item) then return 'no_price_stop'; end if;
  if bill and p > 0 then return 'patient'; end if;
  if incl or exists (select 1 from clinic_reception.service_billing b where b.service_id = svc and b.item_id = p_item and not b.billable)
     or exists (select 1 from jsonb_array_elements(coalesce(snap->'bom', '[]')) x where x->>'item_id' = p_item::text) then return 'included'; end if;
  return case when p > 0 then 'included' else 'no_price' end;
end $$;

-- the same item already recorded in this visit, by any way
create function clinic_reception.nurse_supply_seen(p_visit uuid, p_item uuid, p_not uuid default null) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with v as (select x.* from clinic_reception.visits x where x.id = p_visit),
  seen as (
    select 'service' how, o.snapshot->>'name' service, m.actor_id who, max(m.created_at) at, -sum(m.quantity) q
      from clinic_reception.movements m join clinic_reception.orders o on o.id = m.source_id
     where o.visit_id = p_visit and m.item_id = p_item and m.kind in ('included', 'sale') group by 2, 3
    union all
    select 'service', o.snapshot->>'name', d.recorded_by, d.recorded_at, (x->>'quantity')::numeric     -- recorded, posts at «إنهاء الزيارة»
      from clinic_reception.order_done d join clinic_reception.orders o on o.id = d.order_id
      cross join lateral jsonb_array_elements(case when jsonb_typeof(d.payload->'materials') = 'array' then d.payload->'materials' else '[]' end) x
     where d.visit_id = p_visit and d.replayed_at is null and o.status = 'ordered' and x->>'item_id' = p_item::text
    union all
    select 'visit', o.snapshot->>'name', a.created_by, a.created_at, a.quantity
      from clinic_reception.visit_supply_adds a join clinic_reception.orders o on o.id = a.order_id where a.visit_id = p_visit and a.item_id = p_item
    union all
    select 'extra', null, s.created_by, s.created_at, s.quantity
      from clinic_reception.patient_supplies s join clinic_reception.items i on i.id = p_item and i.inventory_item_id = s.item_id where s.visit_id = p_visit
    union all
    select 'sale', null, s.created_by, s.created_at, l.quantity - l.returned_qty
      from clinic_reception.supply_sale_lines l join clinic_reception.supply_sales s on s.id = l.sale_id join v on s.patient_id = v.patient_id
     where l.item_id = p_item and l.quantity > l.returned_qty and (s.visit_id = v.id or s.visit_id is null and clinic_reception.business_day(s.created_at) = clinic_reception.business_day(v.opened_at))
    union all
    select 'nurse', o.snapshot->>'name', n.created_by, n.created_at, n.quantity
      from clinic_reception.nurse_supplies n join clinic_reception.orders o on o.id = n.order_id
     where n.visit_id = p_visit and n.item_id = p_item and n.status in ('waiting', 'confirmed', 'parked') and n.id is distinct from p_not)
  select coalesce(jsonb_agg(jsonb_build_object('how', how, 'service', service, 'by', clinic_reception.admin_name(who), 'at', at, 'quantity', q) order by at), '[]') from seen where q > 0
$$;

-- what the shelf has for the next nurse: the real balance less what other nurses already recorded and reception did not answer yet; an expired batch is not available
create function clinic_reception.nurse_supply_free(p_location uuid, p_item uuid, p_not uuid default null) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select sum(m.quantity_delta) from clinic_reception.items i join clinic_reception.locations l on l.id = p_location
                     join public.inventory_movements m on m.item_id = i.inventory_item_id and m.location_id = l.inventory_location_id
                     left join public.inventory_lots t on t.id = m.lot_id
                    where i.id = p_item and (t.expiry_date is null or t.expiry_date >= clinic_reception.today())), 0)
       - coalesce((select sum(n.quantity) from clinic_reception.nurse_supplies n where n.location_id = p_location and n.item_id = p_item and n.status in ('waiting', 'confirmed') and n.id is distinct from p_not), 0)
$$;

-- the confirmed line goes on the bill through the existing «add»; returns the id of the added supply
create function clinic_reception.nurse_supply_post(n clinic_reception.nurse_supplies) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; who text;
begin
  r := public.clinic_reception_visit_supplies(n.workspace_id, 'add', jsonb_build_object('order_id', n.order_id, 'item_id', n.item_id, 'location_id', n.location_id, 'quantity', n.quantity,
         'token', n.id, 'confirm_duplicate', true, 'confirm_included', true));
  select a.amount into n.unit_price from clinic_reception.visit_supply_adds a where a.id = (r->>'id')::uuid;
  if n.unit_price is distinct from n.amount then raise exception 'تغيّر سعر «%» بعد فتح القائمة. راجعها مرة أخرى.', (select i.name from clinic_reception.items i where i.id = n.item_id) using hint = 'nurse_supplies_price'; end if;
  who := clinic_reception.admin_name(n.created_by);
  update public.inventory_movements m set note = left('مستلزمات سجلها التمريض (' || who || ') وأكدها الاستقبال', 250)
   where m.id in (select x.inventory_movement_id from clinic_reception.movements x where x.workspace_id = n.workspace_id and x.source_id = (r->>'id')::uuid);
  return (r->>'id')::uuid;
end $$;

create function clinic_reception.nurse_supplies_at_close() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare n clinic_reception.nurse_supplies; x uuid; was text;
begin
  if exists (select 1 from clinic_reception.nurse_supplies s where s.visit_id = new.id and s.status = 'waiting') then
    raise exception 'سجّل التمريض مستلزمات لهذه الزيارة ولم يراجعها الاستقبال بعد. راجعها ثم أنهِ الزيارة.' using hint = 'nurse_supplies'; end if;
  for n in select s.* from clinic_reception.nurse_supplies s where s.visit_id = new.id and s.status = 'confirmed' order by s.created_at, s.line_no for update loop
    was := current_setting('clinic_reception.performer_exec', true);
    perform set_config('clinic_reception.performer_exec', new.workspace_id::text, true);
    x := clinic_reception.nurse_supply_post(n);
    perform set_config('clinic_reception.performer_exec', coalesce(was, ''), true);
    update clinic_reception.nurse_supplies s set status = 'added', add_id = x where s.id = n.id;
  end loop;
  return new;
end $$;
create trigger nurse_supplies_at_close before update of status on clinic_reception.visits
  for each row when (old.status = 'open' and new.status = 'completed') execute function clinic_reception.nurse_supplies_at_close();

create function public.nurse_supplies(p_workspace uuid, p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; nrs boolean; desk boolean; follow boolean; v clinic_reception.visits; o clinic_reception.orders; n clinic_reception.nurse_supplies; it clinic_reception.items; sc jsonb; x jsonb; seen jsonb;
  tok uuid; loc uuid; oid uuid; q numeric; k text; why text; i int := 0; ids uuid[]; r jsonb; amt numeric; add uuid; added int := 0; total numeric := 0; lft numeric;
begin
  p := coalesce(p, '{}');
  if jsonb_typeof(p) <> 'object' or octet_length(p::text) > 20000 then raise exception 'طلب غير صالح'; end if;
  me := clinic_reception.access(p_workspace, 'view');
  nrs := coalesce(clinic_reception.is_nurse(me) or clinic_reception.is_doctor_assistant(me), false);
  desk := public.has_role('reception') or public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('customer_service');
  follow := public.has_role('head_nursing') or public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager');

  if p_action = 'state' then
    return jsonb_build_object('on', clinic_reception.nurse_supplies_on(), 'record', nrs, 'confirm', desk, 'parked', case when follow then (select count(*) from clinic_reception.nurse_supplies s where s.workspace_id = p_workspace and s.status = 'parked') end);

  elsif p_action in ('context', 'save', 'undo') then
    if not nrs then raise exception 'تسجيل مستلزمات المريض للتمريض فقط' using errcode = '42501'; end if;
    if p_action <> 'undo' and not clinic_reception.nurse_supplies_on() then raise exception 'تسجيل مستلزمات المريض غير مفعّل'; end if;
  elsif p_action in ('waiting', 'confirm', 'refuse', 'park') then
    if not desk then raise exception 'مراجعة مستلزمات التمريض للاستقبال' using errcode = '42501'; end if;
  elsif p_action in ('parked', 'settle') then
    if not follow then raise exception 'متابعة الأصناف بلا سعر للإدارة ورئيس التمريض' using errcode = '42501'; end if;
  else raise exception 'إجراء غير معروف'; end if;

  if p_action in ('save', 'undo', 'confirm', 'refuse', 'park', 'settle') then
    perform 1 from clinic_reception.workspaces w where w.id = p_workspace for update; end if;         -- the lock every command takes first: one shelf, one visit, one answer at a time
  if p_action in ('context', 'save', 'waiting', 'confirm') then
    begin
      if nullif(p->>'visit_id', '') is not null then select * into v from clinic_reception.visits where id = (p->>'visit_id')::uuid and workspace_id = p_workspace;
      else select * into v from clinic_reception.visits where appointment_id = nullif(p->>'appointment_id', '')::uuid and workspace_id = p_workspace; end if;
    exception when invalid_text_representation then v := null; end;
    if v.id is null and p_action = 'waiting' then return jsonb_build_object('visit_id', null, 'lines', '[]'::jsonb); end if;
  end if;

  if p_action = 'context' then
    if v.id is null then return jsonb_build_object('open', false, 'why', 'تُسجَّل المستلزمات بعد تسجيل وصول المريض.', 'orders', '[]'::jsonb, 'stores', '[]'::jsonb, 'lines', '[]'::jsonb); end if;
    sc := clinic_reception.performer_scope(p_workspace);
    return (
      with od as materialized (select y.id, y.snapshot->>'name' as name, y.status, y.created_at, array(select l.id from unnest(clinic_reception.dept_locations(p_workspace, y.snapshot->>'department')) l(id)) as stores
                    from clinic_reception.orders y where y.visit_id = v.id and y.status <> 'cancelled' and clinic_reception.performer_dept_ok(sc, y.snapshot->>'department')),
      st as materialized (select l.id, l.name from clinic_reception.locations l where l.id in (select unnest(od.stores) from od)),
      shelf as materialized (select st.id as loc, i.id, i.name, i.unit, clinic_reception.nurse_supply_free(st.id, i.id) as free from st cross join clinic_reception.items i
                  where i.workspace_id = p_workspace and exists (select 1 from public.inventory_movements m join clinic_reception.locations l on l.id = st.id and l.inventory_location_id = m.location_id where m.item_id = i.inventory_item_id))
      select jsonb_build_object('open', v.status = 'open', 'why', case when v.status <> 'open' then 'انتهت الزيارة. أي صنف آخر يسجله الاستقبال.' end, 'visit_id', v.id,
        'patient', (select jsonb_build_object('name', c.name, 'file_no', c.file_no) from clinic_reception.patients c where c.id = v.patient_id),
        'orders', coalesce((select jsonb_agg(jsonb_build_object('id', od.id, 'name', od.name, 'done', od.status = 'completed', 'stores', to_jsonb(od.stores),
            'kinds', (select coalesce(jsonb_object_agg(z.id, left(clinic_reception.nurse_supply_kind(od.id, z.id), 8)), '{}') from (select distinct s.id from shelf s where s.loc = any(od.stores) and s.free > 0) z)) order by od.created_at, od.id) from od), '[]'),
        'stores', coalesce((select jsonb_agg(jsonb_build_object('id', st.id, 'name', st.name, 'items', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'unit', s.unit, 'free', s.free) order by s.name), '[]') from shelf s where s.loc = st.id and s.free > 0))
            order by (st.name ~ 'أدوية'), st.name) from st), '[]'),
        'lines', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'item', g.name, 'unit', g.unit, 'quantity', s.quantity, 'store', l.name, 'service', y.snapshot->>'name', 'by', clinic_reception.admin_name(s.created_by), 'mine', s.created_by = me,
            'can_undo', s.status = 'waiting' and (s.created_by = me or public.has_role('head_nursing')), 'at', s.created_at, 'status', s.status, 'note', case when s.status = 'refused' then s.note end) order by s.created_at desc, s.line_no)
          from clinic_reception.nurse_supplies s join clinic_reception.items g on g.id = s.item_id join clinic_reception.locations l on l.id = s.location_id join clinic_reception.orders y on y.id = s.order_id
         where s.visit_id = v.id and s.status <> 'withdrawn'), '[]')));

  elsif p_action = 'save' then
    begin tok := nullif(p->>'token', '')::uuid; loc := nullif(p->>'location_id', '')::uuid; oid := nullif(p->>'order_id', '')::uuid; exception when invalid_text_representation then tok := null; end;
    if tok is null then raise exception 'طلب غير صالح'; end if;
    if exists (select 1 from clinic_reception.nurse_supplies s where s.created_by = me and s.token = tok) then return public.nurse_supplies(p_workspace, 'context', p - 'lines'); end if;   -- pressed twice: once
    if v.id is null or v.status <> 'open' then raise exception 'الزيارة غير مفتوحة. أي صنف آخر يسجله الاستقبال.'; end if;
    select * into o from clinic_reception.orders y where y.id = oid and y.visit_id = v.id and y.status <> 'cancelled';
    if o.id is null then raise exception 'اختر الخدمة التي استُخدمت فيها المستلزمات'; end if;
    if not clinic_reception.performer_dept_ok(clinic_reception.performer_scope(p_workspace), o.snapshot->>'department') then raise exception 'هذه الخدمة ليست من قسمك' using errcode = '42501'; end if;
    if loc is null or not (loc = any(clinic_reception.dept_locations(p_workspace, o.snapshot->>'department'))) then raise exception 'اختر مخزن القسم'; end if;
    if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') not between 1 and 30 then raise exception 'أضف صنفًا واحدًا على الأقل'; end if;
    if (select count(distinct y->>'item_id') from jsonb_array_elements(p->'lines') y) <> jsonb_array_length(p->'lines') then raise exception 'الصنف مكرر. اجمع الكمية في سطر واحد.'; end if;
    for x in select y from jsonb_array_elements(p->'lines') y order by y->>'item_id' loop
      begin select * into it from clinic_reception.items y where y.id = nullif(x->>'item_id', '')::uuid and y.workspace_id = p_workspace; exception when invalid_text_representation then it := null; end;
      if it.id is null then raise exception 'الصنف غير متاح'; end if;
      q := clinic_reception.number(x->>'quantity', 3);
      lft := clinic_reception.nurse_supply_free(loc, it.id);
      if q > lft then raise exception 'المتاح من «%» في هذا المخزن %', it.name, trim_scale(greatest(lft, 0)); end if;
      if not coalesce((p->>'again')::boolean, false) and jsonb_array_length(clinic_reception.nurse_supply_seen(v.id, it.id)) > 0 then
        raise exception 'صنف «%» مسجل من قبل في هذه الزيارة. أكّد أنها كمية أخرى.', it.name using hint = 'nurse_supplies_seen'; end if;
      i := i + 1;
      insert into clinic_reception.nurse_supplies(workspace_id, visit_id, order_id, item_id, location_id, quantity, again, token, line_no, created_by)
        values (p_workspace, v.id, o.id, it.id, loc, q, coalesce((p->>'again')::boolean, false), tok, i, me);
    end loop;
    return public.nurse_supplies(p_workspace, 'context', jsonb_build_object('visit_id', v.id));

  elsif p_action = 'waiting' then
    -- the prices the «add» will find: it brings the reception prices up to date with the stock first, so they are brought up to date before they are shown
    if exists (select 1 from clinic_reception.nurse_supplies s where s.visit_id = v.id and s.status = 'waiting') then
      perform 1 from clinic_reception.workspaces w where w.id = p_workspace for update; perform clinic_reception.sync_stock(p_workspace); end if;
    return jsonb_build_object('visit_id', v.id, 'open', v.status = 'open',
      'orders', coalesce((select jsonb_agg(jsonb_build_object('id', y.id, 'name', y.snapshot->>'name') order by y.created_at) from clinic_reception.orders y where y.visit_id = v.id and y.status = 'completed'), '[]'),
      'lines', coalesce((select jsonb_agg(jsonb_build_object('id', z.id, 'item', z.item, 'unit', z.unit, 'quantity', z.quantity, 'store', z.store, 'order_id', z.order_id, 'service', z.service, 'order_status', z.ostatus, 'by', clinic_reception.admin_name(z.created_by),
          'mine', z.created_by = me, 'at', z.created_at, 'again', z.again, 'kind', z.kind, 'unit_price', case when z.kind = 'patient' then z.sale_price end, 'amount', case when z.kind = 'patient' then round(z.quantity * z.sale_price, 2) else 0 end,
          'seen', clinic_reception.nurse_supply_seen(v.id, z.item_id, z.id)) order by z.created_at, z.line_no)
        from (select s.*, g.name item, g.unit, g.sale_price, l.name store, y.snapshot->>'name' service, clinic_reception.nurse_supply_kind(s.order_id, s.item_id) kind,
                     case when y.status = 'ordered' and exists (select 1 from clinic_reception.order_done d where d.order_id = y.id and d.replayed_at is null) then 'staged' else y.status end ostatus
                from clinic_reception.nurse_supplies s join clinic_reception.items g on g.id = s.item_id join clinic_reception.locations l on l.id = s.location_id join clinic_reception.orders y on y.id = s.order_id
               where s.visit_id = v.id and s.status = 'waiting') z), '[]'));

  elsif p_action = 'confirm' then
    perform clinic_reception.access(p_workspace, 'execute');
    if v.id is null then raise exception 'الزيارة غير موجودة'; end if;
    if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') not between 1 and 100 then raise exception 'طلب غير صالح'; end if;
    if v.status <> 'open' then raise exception 'انتهت الزيارة. اضغط «تعديل قبل التحصيل» أولًا.'; end if;
    perform clinic_reception.sync_stock(p_workspace);
    for x in select y from jsonb_array_elements(p->'lines') y order by y->>'id' loop
      select * into n from clinic_reception.nurse_supplies s where s.id = (x->>'id')::uuid and s.visit_id = v.id for update;
      if n.id is null then raise exception 'السطر غير موجود'; end if;
      if n.status in ('added', 'confirmed') then continue; end if;                                     -- a second press, or a colleague was faster
      select * into it from clinic_reception.items y where y.id = n.item_id;
      if n.status <> 'waiting' then raise exception 'تغيّرت حالة «%». حدّث القائمة.', it.name; end if;
      if n.created_by = me then raise exception 'سجّلت «%» بنفسك، ويؤكده موظف آخر.', it.name using errcode = '42501'; end if;
      if nullif(x->>'order_id', '') is not null then n.order_id := (x->>'order_id')::uuid; end if;      -- the service was cancelled meanwhile: another service of the same visit
      select * into o from clinic_reception.orders y where y.id = n.order_id and y.visit_id = v.id for update;
      if o.id is null or o.status = 'cancelled' then raise exception 'أُلغيت الخدمة المسجل عليها «%». اختر خدمة أخرى أو لا تُضِفه.', it.name; end if;
      if o.status <> 'completed' and not exists (select 1 from clinic_reception.order_done d where d.order_id = o.id and d.replayed_at is null) then
        raise exception 'نفّذ خدمة «%» أولًا، ثم أكّد مستلزماتها.', o.snapshot->>'name' using hint = 'nurse_supplies_order'; end if;
      k := clinic_reception.nurse_supply_kind(o.id, it.id); seen := clinic_reception.nurse_supply_seen(v.id, it.id, n.id);
      if k = 'no_price_stop' then raise exception 'لا يوجد سعر بيع لصنف «%». اتركه للمراجعة حتى يُحدد سعره.', it.name using hint = 'nurse_supplies_no_price'; end if;
      if k = 'no_price' and not coalesce((x->>'free')::boolean, false) then raise exception 'لا يوجد سعر بيع لصنف «%». أكّد صرفه بدون مبلغ أو اتركه للمراجعة.', it.name using hint = 'nurse_supplies_no_price'; end if;
      if jsonb_array_length(seen) > 0 and not coalesce((x->>'again')::boolean, false) then raise exception 'صنف «%» مسجل من قبل في هذه الزيارة. حدد: كمية أخرى أم نفس الكمية.', it.name using hint = 'nurse_supplies_seen'; end if;
      n.unit_price := case when k = 'patient' then it.sale_price else 0 end; n.amount := round(n.quantity * n.unit_price, 2);
      if clinic_reception.number(coalesce(nullif(x->>'amount', ''), '0'), 2, true) is distinct from n.amount then raise exception 'تغيّر سعر «%» بعد فتح القائمة. راجعها مرة أخرى.', it.name using hint = 'nurse_supplies_price'; end if;
      add := case when o.status = 'completed' then clinic_reception.nurse_supply_post(n) end;
      update clinic_reception.nurse_supplies s set status = case when add is null then 'confirmed' else 'added' end, add_id = add, order_id = n.order_id, unit_price = n.unit_price, amount = n.amount,
             decided_by = me, decided_at = now(), note = case when k = 'no_price' then 'بدون مبلغ' end where s.id = n.id;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'nurse_supply_confirm', n.id,
        jsonb_build_object('item', it.name, 'quantity', n.quantity, 'amount', n.amount, 'kind', k, 'again', coalesce((x->>'again')::boolean, false), 'recorded_by', n.created_by));
      added := added + 1; total := total + n.amount;
    end loop;
    return jsonb_build_object('added', added, 'total', total);

  elsif p_action = 'parked' then
    return jsonb_build_object('rows', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'item', g.name, 'unit', g.unit, 'quantity', s.quantity, 'store', l.name, 'service', y.snapshot->>'name', 'file_no', c.file_no,
        'by', clinic_reception.admin_name(s.created_by), 'parked_by', clinic_reception.admin_name(s.decided_by), 'at', s.created_at, 'priced', g.sale_price > 0) order by s.created_at)
      from clinic_reception.nurse_supplies s join clinic_reception.items g on g.id = s.item_id join clinic_reception.locations l on l.id = s.location_id join clinic_reception.orders y on y.id = s.order_id
      join clinic_reception.visits z on z.id = s.visit_id join clinic_reception.patients c on c.id = z.patient_id where s.workspace_id = p_workspace and s.status = 'parked'), '[]'));
  end if;

  -- one line: undo · refuse · park · settle
  begin select * into n from clinic_reception.nurse_supplies s where s.id = nullif(p->>'id', '')::uuid and s.workspace_id = p_workspace for update; exception when invalid_text_representation then n := null; end;
  if n.id is null then raise exception 'السطر غير موجود'; end if;
  why := nullif(btrim(coalesce(p->>'reason', p->>'note', '')), '');
  if length(why) > 250 then raise exception 'الحد الأقصى 250 حرفًا'; end if;
  if p_action = 'settle' then
    if n.status = 'settled' then return jsonb_build_object('ok', true); end if;
    if n.status <> 'parked' then raise exception 'هذا السطر ليس في انتظار سعر'; end if;
    if length(coalesce(why, '')) < 3 then raise exception 'اكتب ما تم بخصوص الصنف'; end if;
    update clinic_reception.nurse_supplies s set status = 'settled', note = why, settled_by = me, settled_at = now() where s.id = n.id;
  else
    if n.status <> 'waiting' then raise exception '%', case when n.status in ('added', 'confirmed') then 'أضافه الاستقبال إلى الحساب. أي تعديل الآن من الاستقبال.' else 'تغيّرت حالة السطر. حدّث القائمة.' end; end if;
    if p_action = 'undo' then
      if n.created_by <> me and not public.has_role('head_nursing') then raise exception 'يعدّله من سجله أو رئيس التمريض' using errcode = '42501'; end if;
      if nullif(p->>'quantity', '') is not null then
        q := clinic_reception.number(p->>'quantity', 3);
        lft := clinic_reception.nurse_supply_free(n.location_id, n.item_id, n.id);
        if q > lft then raise exception 'المتاح في هذا المخزن %', trim_scale(greatest(lft, 0)); end if;
        insert into clinic_reception.nurse_supplies(workspace_id, visit_id, order_id, item_id, location_id, quantity, again, token, line_no, created_by)
          values (n.workspace_id, n.visit_id, n.order_id, n.item_id, n.location_id, q, n.again, n.id, 1, me);
      end if;
      update clinic_reception.nurse_supplies s set status = 'withdrawn', decided_by = me, decided_at = now() where s.id = n.id;
      return public.nurse_supplies(p_workspace, 'context', jsonb_build_object('visit_id', n.visit_id));
    end if;
    perform clinic_reception.access(p_workspace, 'execute');
    if p_action = 'refuse' and length(coalesce(why, '')) < 3 then raise exception 'اكتب السبب'; end if;
    if p_action = 'park' and clinic_reception.nurse_supply_kind(n.order_id, n.item_id) not like 'no_price%' then raise exception 'لهذا الصنف سعر بيع. أضفه إلى الحساب أو اكتب سبب عدم إضافته.'; end if;
    update clinic_reception.nurse_supplies s set status = case p_action when 'refuse' then 'refused' else 'parked' end, decided_by = me, decided_at = now(), note = why where s.id = n.id;
  end if;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'nurse_supply_' || p_action, n.id, jsonb_build_object('quantity', n.quantity, 'item_id', n.item_id, 'note', why, 'recorded_by', n.created_by));
  return jsonb_build_object('ok', true);
end $$;

revoke all on function clinic_reception.nurse_supplies_on(), clinic_reception.nurse_supply_kind(uuid, uuid), clinic_reception.nurse_supply_seen(uuid, uuid, uuid), clinic_reception.nurse_supply_free(uuid, uuid, uuid),
  clinic_reception.nurse_supply_post(clinic_reception.nurse_supplies), clinic_reception.nurse_supplies_at_close() from public, anon, authenticated;
revoke all on function public.nurse_supplies(uuid, text, jsonb) from public, anon;
grant execute on function public.nurse_supplies(uuid, text, jsonb) to authenticated;

-- «استهلاك أمس»: a billed supply is a recorded supply (only while the switch is on)
do $$ declare d text := pg_get_functiondef('clinic_reception.visit_usage_full(uuid,text,jsonb)'::regprocedure);
  a1 text := $t$and m.source_id = od.id and m.kind = 'included') bom_cost$t$;
  b1 text := $t$and (m.source_id = od.id and (m.kind = 'included' or m.kind = 'sale' and clinic_reception.nurse_supplies_on())
                    or clinic_reception.nurse_supplies_on() and m.source_id in (select va.id from clinic_reception.visit_supply_adds va where va.order_id = od.id))) bom_cost$t$;
  a2 text := $t$      if rx is null or rloc is null then raise exception 'تعذر قراءة ربط «%» أو المخزن', it.name; end if;$t$;
  b2 text := $t$
      if clinic_reception.nurse_supplies_on() and (exists (select 1 from clinic_reception.movements bm where bm.source_id = ord.id and bm.item_id = rx and bm.kind = 'sale')
           or exists (select 1 from clinic_reception.visit_supply_adds va where va.order_id = ord.id and va.item_id = rx)) then
        raise exception 'صنف «%» مسجل على هذه الخدمة من قبل. احذفه من القائمة حتى لا يُخصم مرتين.', it.name; end if;$t$;
begin
  if length(d) - length(replace(d, a1, '')) <> length(a1) or length(d) - length(replace(d, a2, '')) <> length(a2) then raise exception 'نقطة التعديل غير موجودة — لم يُطبَّق أي شيء'; end if;
  execute replace(replace(d, a1, b1), a2, a2 || b2);
  if md5(pg_get_functiondef('clinic_reception.visit_usage_full(uuid,text,jsonb)'::regprocedure)) <> '0049ebf972cf8f28db8f2aaebc9da542' then raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
