-- Live dry-run of 20270103110000_nurse_patient_supplies.sql: a nurse records the supplies of a patient, reception confirms them. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept.
-- Invented only: staff accounts, a patient, a visit, services, five items with their stock. No real person, price or figure is printed. The switch is turned on inside this transaction only.
-- Needs one live store that the nursing of the general section may issue from. tests/nurse-patient-supplies-sql.cjs fails if the two bodies below differ from the files.
begin;
set local statement_timeout = '180s';
savepoint supplies_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n int generated always as identity, step text, ok boolean, actual text);
create temp table defs as select p.oid, p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) h, p.proacl::text acl, p.proowner from pg_proc p join pg_namespace s on s.oid = p.pronamespace
  where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f';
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
insert into dry(step, ok, actual) select '01 one function changed; its owner and rights as before', count(*) = 1 and bool_and(d.acl is not distinct from p.proacl::text and d.proowner = p.proowner), string_agg(d.f, ', ')
  from defs d join pg_proc p on p.oid = d.oid where d.h <> md5(pg_get_functiondef(d.oid));
insert into dry(step, ok, actual) select '02 the helpers and the table are closed; only the one door is open to signed-in people', count(*) = 7 and bool_and((p.proname = 'nurse_supplies') = has_function_privilege('authenticated', p.oid, 'execute')) and not bool_or(has_function_privilege('anon', p.oid, 'execute'))
  and not has_table_privilege('authenticated', 'clinic_reception.nurse_supplies', 'select') and (select relrowsecurity from pg_class where oid = 'clinic_reception.nurse_supplies'::regclass), count(*)::text
  from pg_proc p where p.pronamespace in ('public'::regnamespace, 'clinic_reception'::regnamespace) and p.proname ~ '^nurse_suppl(y|ies)';
insert into dry(step, ok, actual) select '03 the switch is off', not clinic_reception.nurse_supplies_on(), null;

create function pg_temp.act_as(p_user uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', p_user::text, true);
end $f$;
create function pg_temp.say(p_ws uuid, p_user uuid, p_action text, p jsonb default '{}') returns jsonb language plpgsql as $f$ declare h text; begin
  perform pg_temp.act_as(p_user); return public.nurse_supplies(p_ws, p_action, p);
exception when others then get stacked diagnostics h = pg_exception_hint; return jsonb_build_object('error', sqlerrm, 'hint', h); end $f$;
create function pg_temp.bal(p_item uuid) returns numeric language sql as $f$ select coalesce(sum(m.quantity_delta), 0) from public.inventory_movements m join clinic_reception.items i on i.inventory_item_id = m.item_id where i.id = p_item $f$;
create function pg_temp.inv(p_order uuid) returns numeric language sql as $f$ select amount from clinic_reception.invoices where order_id = p_order $f$;
create function pg_temp.line(p jsonb, p_item text) returns jsonb language sql as $f$ select x from jsonb_array_elements(p->'lines') x where x->>'item' = p_item limit 1 $f$;

do $$
declare at text := 'fixture'; ws uuid; u uuid[]; a uuid[] := '{}'; g uuid; i int; r jsonb; r2 jsonb; w jsonb; c jsonb; st uuid; ist uuid; t text; e text; h text; b numeric; money0 numeric; cash0 numeric; cash1 numeric;
  pat uuid := gen_random_uuid(); prov uuid := gen_random_uuid(); s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); ap uuid := gen_random_uuid(); vis uuid := gen_random_uuid(); o1 uuid := gen_random_uuid(); o2 uuid := gen_random_uuid(); ap2 uuid := gen_random_uuid(); vis2 uuid := gen_random_uuid(); o3 uuid := gen_random_uuid();
  it uuid[] := '{}'; iv uuid; lt uuid; tok uuid := gen_random_uuid(); d date := (now() at time zone 'Africa/Cairo')::date; L0 jsonb;
  names constant text[] := array['شاش تجربة استقبال', 'جوانتي تجربة استقبال', 'قطن تجربة بلا سعر', 'محلول تجربة بلا سعر', 'لاصق تجربة استقبال'];
  cost constant numeric[] := array[10, 2, 3, 4, 5]; nm constant text[] := array['ممرضة تجربة أولى', 'ممرضة تجربة ثانية', 'استقبال تجربة أول', 'رئيسة تمريض تجربة', 'محاسبة تجربة', 'مديرة تجربة'];
  rl constant text[] := array['nursing', 'nursing', 'reception', 'head_nursing', 'accountant', 'super_admin'];
begin
begin
  select x.id into ws from clinic_reception.workspaces x where x.mode = 'live' order by x.id limit 1;
  if ws is null then raise exception 'no live workspace'; end if;
  for i in 1 .. 6 loop
    u[i] := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u[i], 'authenticated', 'authenticated', 'nsup-' || left(u[i]::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u[i], 'nsup-' || left(u[i]::text, 8) || '@invalid.test', nm[i], rl[i], true) returning id into g; a[i] := g;
  end loop;
  st := (clinic_reception.dept_locations(ws, 'قسم تجربة'))[1];
  select l.inventory_location_id into ist from clinic_reception.locations l where l.id = st;
  if ist is null then raise exception 'no store of the general section'; end if;
  execute 'set local session_replication_role = replica';
  insert into clinic_reception.patients(id, workspace_id, file_no, name, phone, created_by) values (pat, ws, 'ZZ-NSUP-' || left(pat::text, 8), 'زمردة تجربة مستلزمات', '', a[3]);
  insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers, to_jsonb(y) || jsonb_build_object('id', prov, 'name', 'طبيبة تجربة مستلزمات', 'doctor_key', null, 'department', 'قسم تجربة'))).*
    from clinic_reception.providers y where y.workspace_id = ws order by y.id limit 1;
  insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(y) || jsonb_build_object('id', x.id, 'code', 'ZZ-NSUP-' || left(x.id::text, 8), 'name', x.name, 'department', 'قسم تجربة', 'bom', '[]'::jsonb, 'supplies_included', false, 'pricing_service_id', null))).*
    from (select * from clinic_reception.services z where z.workspace_id = ws order by z.id limit 1) y, (values (s1, 'غيار تجربة'), (s2, 'كشف تجربة')) x(id, name);
  insert into clinic_reception.appointments(id, workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    select x.id, ws, pat, prov, s1, now() + x.n * interval '30 minutes', now() + x.n * interval '30 minutes' + interval '20 minutes', 'arrived', a[3] from (values (ap, 0), (ap2, 1)) x(id, n);
  insert into clinic_reception.visits(id, workspace_id, appointment_id, patient_id, opened_by) values (vis, ws, ap, pat, a[3]), (vis2, ws, ap2, pat, a[3]);
  insert into clinic_reception.orders(id, workspace_id, visit_id, service_id, provider_id, price, snapshot, status, completed_at, created_by, net_revenue)
    select x.id, ws, x.v, x.s, prov, 100, jsonb_build_object('name', x.name, 'department', 'قسم تجربة', 'bom', '[]'::jsonb), x.st, case when x.st = 'completed' then now() end, a[3], case when x.st = 'completed' then 100 else 0 end
      from (values (o1, vis, s1, 'غيار تجربة', 'completed'), (o2, vis, s2, 'كشف تجربة', 'ordered'), (o3, vis2, s2, 'كشف تجربة', 'ordered')) x(id, v, s, name, st);
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description) values (ws, pat, vis, o1, 'service', 100, 'غيار تجربة');
  -- the store and the reception hold the same price: since 20270103220000 the store's price is the source, before it the cost and the margin were
  for i in 1 .. 5 loop
    insert into public.inventory_items(name, category, base_unit, markup_percent, current_sale_price, track_lots, created_by) values (names[i], 'عام', 'قطعة', 50, case when i in (3, 4) then 0 else round(cost[i] * 1.5, 2) end, true, a[6]) returning id into iv;
    insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, created_by) values (iv, 'ZZ-' || i, d + 300, 20, cost[i], a[6]) returning id into lt;
    insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, reference_type, note, created_by) values (iv, ist, lt, 'opening_balance', 20, cost[i], 'import', 'تجربة', a[6]);
    insert into clinic_reception.items(id, workspace_id, code, name, unit, markup, sale_price, highest_cost, track_expiry, inventory_item_id, patient_billable)
      values (gen_random_uuid(), ws, 'ZZ-NSUP-' || left(iv::text, 8), names[i], 'قطعة', 50, round(cost[i] * 1.5, 2), cost[i], true, iv, i in (1, 4, 5)) returning id into g;
    it := it || g;
  end loop;
  insert into clinic_reception.service_billing(workspace_id, service_id, item_id, billable, updated_by) values (ws, s1, it[2], false, a[6]);
  execute 'set local session_replication_role = origin';
  -- two items have no sale price, as an item whose price nobody set yet (the margin is zero of zero); the price rounding of the server may move the others: every amount below is read, never assumed
  execute 'set local session_replication_role = replica';
  update public.inventory_lots x set unit_cost = 0 from clinic_reception.items y where y.inventory_item_id = x.item_id and y.id in (it[3], it[4]);
  update public.inventory_movements x set unit_cost = 0 from clinic_reception.items y where y.inventory_item_id = x.item_id and y.id in (it[3], it[4]);
  update clinic_reception.items y set sale_price = 0, highest_cost = 0 where y.id in (it[3], it[4]);
  execute 'set local session_replication_role = origin';
  select coalesce(sum(x.debit - x.credit), 0) into cash0 from clinic_finance.lines x join clinic_finance.entries y on y.id = x.entry_id where y.created_by = any(a) and x.account like '11%' and x.account not in ('1122', '1131');

  at := '10 switch off';
  r := pg_temp.say(ws, u[1], 'context', jsonb_build_object('appointment_id', ap)); r2 := pg_temp.say(ws, u[1], 'save', jsonb_build_object('appointment_id', ap, 'token', tok)); w := pg_temp.say(ws, u[3], 'waiting', jsonb_build_object('visit_id', vis));
  insert into dry(step, ok, actual) values ('10 while it is off a nurse cannot record, and reception has nothing waiting', r ? 'error' and r2 ? 'error' and w->'lines' = '[]' and pg_temp.say(ws, u[1], 'state')->>'on' = 'false', r->>'error');
  create or replace function clinic_reception.nurse_supplies_on() returns boolean language sql stable set search_path = pg_catalog as $f$ select true $f$;   -- this transaction only

  at := '11 context';
  c := pg_temp.say(ws, u[1], 'context', jsonb_build_object('appointment_id', ap));
  select x into r from jsonb_array_elements(c->'orders') x where x->>'id' = o1::text; select x into r2 from jsonb_array_elements(c->'orders') x where x->>'id' = o2::text;
  insert into dry(step, ok, actual) values ('11 the nurse sees the services, the store and the shelf, each item with who pays for it', jsonb_array_length(c->'orders') = 2 and r->'kinds'->>it[1]::text = 'patient' and r->'kinds'->>it[2]::text = 'included' and r2->'kinds'->>it[2]::text = 'patient'
    and r->'kinds'->>it[3]::text = 'no_price' and r->'kinds'->>it[4]::text = 'no_price', coalesce(c->>'error', left((r->'kinds')::text, 60)));
  insert into dry(step, ok, actual) values ('12 no price, cost or amount in the answer to nursing', not c::text ~* '"[a-z_]*(price"|cost|amount|value|sale)[a-z_]*"?:', null);

  at := '20 save'; b := pg_temp.bal(it[1]); money0 := pg_temp.inv(o1);
  L0 := jsonb_build_object('appointment_id', ap, 'order_id', o1, 'location_id', st, 'token', tok, 'lines', jsonb_build_array(jsonb_build_object('item_id', it[1], 'quantity', 2), jsonb_build_object('item_id', it[2], 'quantity', 3), jsonb_build_object('item_id', it[3], 'quantity', 1), jsonb_build_object('item_id', it[4], 'quantity', 1)));
  r := pg_temp.say(ws, u[1], 'save', L0); r2 := pg_temp.say(ws, u[1], 'save', L0);
  insert into dry(step, ok, actual) values ('20 one press records, the same press twice records once; no stock and no amount moves', jsonb_array_length(r->'lines') = 4 and jsonb_array_length(r2->'lines') = 4 and pg_temp.bal(it[1]) = b and pg_temp.inv(o1) = money0, coalesce(r->>'error', r2->>'error'));
  r := pg_temp.say(ws, u[2], 'save', L0 || jsonb_build_object('token', gen_random_uuid(), 'again', true, 'lines', jsonb_build_array(jsonb_build_object('item_id', it[1], 'quantity', b - 1))));
  insert into dry(step, ok, actual) values ('21 the shelf of the next nurse is less by what waits', r->>'error' like 'المتاح من%18%', r->>'error');
  r := pg_temp.say(ws, u[2], 'save', L0 || jsonb_build_object('token', gen_random_uuid(), 'order_id', o2, 'lines', jsonb_build_array(jsonb_build_object('item_id', it[1], 'quantity', 1))));
  insert into dry(step, ok, actual) values ('22 a colleague recording the same item in the visit is asked first', r->>'hint' = 'nurse_supplies_seen', r->>'error');
  r := pg_temp.say(ws, u[3], 'save', L0 || jsonb_build_object('token', gen_random_uuid())); r2 := pg_temp.say(ws, u[1], 'confirm', jsonb_build_object('visit_id', vis, 'lines', '[]'::jsonb));
  insert into dry(step, ok, actual) values ('23 reception does not record here, and nursing does not confirm; an accountant does neither', r ? 'error' and r2 ? 'error' and pg_temp.say(ws, u[5], 'context', jsonb_build_object('appointment_id', ap)) ? 'error' and pg_temp.say(ws, u[5], 'waiting', jsonb_build_object('visit_id', vis)) ? 'error', r2->>'error');

  at := '30 correct a mistake';
  r := pg_temp.say(ws, u[2], 'undo', jsonb_build_object('id', pg_temp.line(pg_temp.say(ws, u[1], 'context', jsonb_build_object('appointment_id', ap)), names[1])->>'id'));
  insert into dry(step, ok, actual) values ('30 a colleague does not change her line', r ? 'error', r->>'error');
  r := pg_temp.say(ws, u[1], 'undo', jsonb_build_object('id', pg_temp.line(pg_temp.say(ws, u[1], 'context', jsonb_build_object('appointment_id', ap)), names[1])->>'id', 'quantity', 4));
  insert into dry(step, ok, actual) values ('31 she corrects her own quantity; the first record stays in the table', pg_temp.line(r, names[1])->>'quantity' = '4.000' and (select count(*) from clinic_reception.nurse_supplies n where n.visit_id = vis and n.item_id = it[1]) = 2, coalesce(r->>'error', pg_temp.line(r, names[1])->>'quantity'));

  at := '40 reception';
  w := pg_temp.say(ws, u[3], 'waiting', jsonb_build_object('appointment_id', ap));
  insert into dry(step, ok, actual) values ('40 reception sees every line with its amount; no price is said, not hidden', jsonb_array_length(w->'lines') = 4 and (pg_temp.line(w, names[1])->>'amount')::numeric = 4 * (select sale_price from clinic_reception.items where id = it[1]) and (pg_temp.line(w, names[1])->>'amount')::numeric > 0
    and pg_temp.line(w, names[2])->>'kind' = 'included' and pg_temp.line(w, names[3])->>'kind' = 'no_price' and pg_temp.line(w, names[4])->>'kind' = 'no_price_stop', coalesce(w->>'error', pg_temp.line(w, names[1])->>'kind'));
  begin perform pg_temp.act_as(u[3]); perform set_config('clinic_reception.performer_exec', ws::text, true); update clinic_reception.visits set status = 'completed', closed_at = now() where id = vis; e := null; exception when others then get stacked diagnostics h = pg_exception_hint; e := h; end;
  insert into dry(step, ok, actual) values ('41 the visit does not close while lines wait', e = 'nurse_supplies' and (select status from clinic_reception.visits where id = vis) = 'open', e);
  r := pg_temp.say(ws, u[3], 'confirm', jsonb_build_object('visit_id', vis, 'lines', jsonb_build_array(jsonb_build_object('id', pg_temp.line(w, names[1])->>'id', 'amount', 1))));
  insert into dry(step, ok, actual) values ('42 another amount than the one on the screen: refused, nothing added', r->>'hint' = 'nurse_supplies_price' and pg_temp.inv(o1) = money0 and pg_temp.bal(it[1]) = b, r->>'error');
  r := pg_temp.say(ws, u[3], 'confirm', jsonb_build_object('visit_id', vis, 'lines', jsonb_build_array(jsonb_build_object('id', pg_temp.line(w, names[4])->>'id', 'amount', 0, 'free', true))));
  r2 := pg_temp.say(ws, u[3], 'confirm', jsonb_build_object('visit_id', vis, 'lines', jsonb_build_array(jsonb_build_object('id', pg_temp.line(w, names[3])->>'id', 'amount', 0))));
  insert into dry(step, ok, actual) values ('43 an item the patient pays for, with no price yet, cannot be added at zero; the other needs an explicit «without an amount»', r->>'hint' = 'nurse_supplies_no_price' and r2->>'hint' = 'nurse_supplies_no_price', r->>'error');

  L0 := jsonb_build_object('visit_id', vis, 'lines', jsonb_build_array(jsonb_build_object('id', pg_temp.line(w, names[1])->>'id', 'amount', pg_temp.line(w, names[1])->>'amount'), jsonb_build_object('id', pg_temp.line(w, names[2])->>'id', 'amount', 0), jsonb_build_object('id', pg_temp.line(w, names[3])->>'id', 'amount', 0, 'free', true)));
  r := pg_temp.say(ws, u[3], 'confirm', L0); r2 := pg_temp.say(ws, u[3], 'confirm', L0);
  insert into dry(step, ok, actual) values ('44 confirmed: the bill is more by exactly the amount shown; a second press adds nothing', (r->>'added')::int = 3 and (r2->>'added')::int = 0 and pg_temp.inv(o1) = money0 + (pg_temp.line(w, names[1])->>'amount')::numeric, coalesce(r->>'error', r2->>'error', r->>'added'));
  insert into dry(step, ok, actual) values ('45 the stock fell once, by exactly what was recorded', pg_temp.bal(it[1]) = b - 4 and pg_temp.bal(it[2]) = b - 3 and pg_temp.bal(it[3]) = b - 1 and pg_temp.bal(it[4]) = b, (b - pg_temp.bal(it[1]))::text);
  insert into dry(step, ok, actual) select '46 one revenue entry 1122 / 4116 with that amount, and the cost of the four lines at cost', sum(x.debit) filter (where x.account = '1122') = (pg_temp.line(w, names[1])->>'amount')::numeric and sum(x.credit) filter (where x.account = '4116') = (pg_temp.line(w, names[1])->>'amount')::numeric
    and sum(x.credit) filter (where x.account = '1131') = 4 * cost[1] + 3 * cost[2] and sum(x.debit) = sum(x.credit) and bool_and(x.account in ('1122', '4116', '1131', '5121', '5123')), string_agg(distinct x.account, ' ')
    from clinic_finance.lines x join clinic_finance.entries y on y.id = x.entry_id where y.created_by = a[3];
  c := pg_temp.say(ws, u[1], 'context', jsonb_build_object('appointment_id', ap)); r := pg_temp.say(ws, u[1], 'undo', jsonb_build_object('id', pg_temp.line(c, names[1])->>'id'));
  insert into dry(step, ok, actual) values ('47 the nurse reads that it was added, and can no longer change it', pg_temp.line(c, names[1])->>'status' = 'added' and r ? 'error' and not c::text ~* '"(amount|unit_price)"', r->>'error');

  at := '50 never twice';
  r := pg_temp.say(ws, u[2], 'save', jsonb_build_object('appointment_id', ap, 'order_id', o1, 'location_id', st, 'token', gen_random_uuid(), 'again', true, 'lines', jsonb_build_array(jsonb_build_object('item_id', it[1], 'quantity', 1))));
  w := pg_temp.say(ws, u[3], 'waiting', jsonb_build_object('visit_id', vis)); money0 := pg_temp.inv(o1);
  r2 := pg_temp.say(ws, u[3], 'confirm', jsonb_build_object('visit_id', vis, 'lines', jsonb_build_array(jsonb_build_object('id', pg_temp.line(w, names[1])->>'id', 'amount', pg_temp.line(w, names[1])->>'amount'))));
  insert into dry(step, ok, actual) values ('50 an item already on the bill is shown with who and when, and is not added without saying it is another quantity', jsonb_array_length(pg_temp.line(w, names[1])->'seen') = 1 and r2->>'hint' = 'nurse_supplies_seen' and pg_temp.inv(o1) = money0, coalesce(r->>'error', r2->>'error'));
  r := pg_temp.say(ws, u[3], 'refuse', jsonb_build_object('id', pg_temp.line(w, names[1])->>'id')); r2 := pg_temp.say(ws, u[3], 'refuse', jsonb_build_object('id', pg_temp.line(w, names[1])->>'id', 'reason', 'نفس الكمية المسجلة'));
  c := pg_temp.say(ws, u[2], 'context', jsonb_build_object('appointment_id', ap));
  insert into dry(step, ok, actual) values ('51 «لا تُضِفه» needs a reason; the nurse reads it, nothing moved', r ? 'error' and (r2->>'ok')::boolean and exists (select 1 from jsonb_array_elements(c->'lines') x where x->>'status' = 'refused' and x->>'note' = 'نفس الكمية المسجلة') and pg_temp.inv(o1) = money0 and pg_temp.bal(it[1]) = b - 4, r->>'error');
  perform pg_temp.act_as(u[6]); t := pg_get_functiondef('clinic_reception.access(uuid,text)'::regprocedure);
  begin perform clinic_reception.visit_usage_full(ws, 'save', jsonb_build_object('token', gen_random_uuid(), 'visit_id', vis, 'order_id', o1, 'lines', jsonb_build_array(jsonb_build_object('item_id', (select inventory_item_id from clinic_reception.items where id = it[1]), 'location_id', ist, 'quantity', 4)))); e := 'saved'; exception when others then e := sqlerrm; end;
  insert into dry(step, ok, actual) values ('52 «استهلاك أمس» does not take a billed item from the stock a second time', e like '%مسجل على هذه الخدمة من قبل%' and pg_temp.bal(it[1]) = b - 4, e);

  at := '60 a service not executed yet';
  r := pg_temp.say(ws, u[1], 'save', jsonb_build_object('appointment_id', ap, 'order_id', o2, 'location_id', st, 'token', gen_random_uuid(), 'lines', jsonb_build_array(jsonb_build_object('item_id', it[5], 'quantity', 2))));
  execute 'set local session_replication_role = replica'; update clinic_reception.items set sale_price = 1 where id = it[5]; execute 'set local session_replication_role = origin';
  w := pg_temp.say(ws, u[3], 'waiting', jsonb_build_object('visit_id', vis)); L0 := jsonb_build_object('visit_id', vis, 'lines', jsonb_build_array(jsonb_build_object('id', pg_temp.line(w, names[5])->>'id', 'amount', pg_temp.line(w, names[5])->>'amount')));
  r2 := pg_temp.say(ws, u[3], 'confirm', L0);
  insert into dry(step, ok, actual) values ('59 a price that was behind the cost is brought up to date before it is shown', (pg_temp.line(w, names[5])->>'unit_price')::numeric > 1 and (pg_temp.line(w, names[5])->>'unit_price')::numeric = (select sale_price from clinic_reception.items where id = it[5]), (pg_temp.line(w, names[5])->>'unit_price'));
  -- an item on the «keep today's price» list of 20270103220000 is shown, and later charged, at the price it keeps (the rows 61 and 71 go on with it)
  if to_regclass('clinic_reception.store_price_keep') is null then insert into dry(step, ok, actual) values ('59b an item that keeps its price on purpose is not priced again', true, 'no such list on this server');
  else
    execute 'set local session_replication_role = replica';
    execute 'insert into clinic_reception.store_price_keep(item_id, price, store_price) select i.id, 6, i.current_sale_price from public.inventory_items i where i.id = $1' using (select inventory_item_id from clinic_reception.items where id = it[5]);
    update clinic_reception.items set sale_price = 6 where id = it[5]; execute 'set local session_replication_role = origin';
    w := pg_temp.say(ws, u[3], 'waiting', jsonb_build_object('visit_id', vis)); L0 := jsonb_build_object('visit_id', vis, 'lines', jsonb_build_array(jsonb_build_object('id', pg_temp.line(w, names[5])->>'id', 'amount', pg_temp.line(w, names[5])->>'amount')));
    execute 'select count(*) from clinic_reception.store_price_keep k join public.inventory_items i on i.id = k.item_id where i.id = $1 and k.price = 6 and i.current_sale_price = k.store_price' into i using (select inventory_item_id from clinic_reception.items where id = it[5]);
    insert into dry(step, ok, actual) values ('59b an item that keeps its price on purpose is not priced again', (pg_temp.line(w, names[5])->>'unit_price')::numeric = 6 and i = 1, pg_temp.line(w, names[5])->>'unit_price');
  end if;
  insert into dry(step, ok, actual) values ('60 recorded during the examination; reception is told to execute the service first', not r ? 'error' and r2->>'hint' = 'nurse_supplies_order', coalesce(r->>'error', r2->>'error'));
  execute 'set local session_replication_role = replica';
  insert into clinic_reception.order_done(order_id, workspace_id, visit_id, action, payload, token, recorded_by) values (o2, ws, vis, 'execute', '{}', gen_random_uuid(), a[3]);
  execute 'set local session_replication_role = origin';
  r := pg_temp.say(ws, u[3], 'confirm', L0);
  insert into dry(step, ok, actual) values ('61 with «التسجيل عند إنهاء الزيارة» the confirmed line waits for the close, and nothing moved yet', (r->>'added')::int = 1 and (select status from clinic_reception.nurse_supplies where id = (pg_temp.line(w, names[5])->>'id')::uuid) = 'confirmed' and pg_temp.bal(it[5]) = 20, coalesce(r->>'error', r->>'added'));

  at := '70 no price, and the close';
  r := pg_temp.say(ws, u[3], 'park', jsonb_build_object('id', pg_temp.line(w, names[4])->>'id')); r2 := pg_temp.say(ws, u[4], 'parked');
  insert into dry(step, ok, actual) values ('70 an item without a price is parked and stays in the list of head nursing and the managers', (r->>'ok')::boolean and exists (select 1 from jsonb_array_elements(r2->'rows') x where x->>'item' = names[4]) and pg_temp.say(ws, u[1], 'parked') ? 'error', r->>'error');
  execute 'set local session_replication_role = replica';
  update clinic_reception.orders set status = 'completed', completed_at = now() where id = o2; update clinic_reception.order_done set replayed_at = now(), replayed_by = a[3] where order_id = o2;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description) values (ws, pat, vis, o2, 'service', 100, 'كشف تجربة');
  execute 'set local session_replication_role = origin';
  perform pg_temp.act_as(u[3]);
  begin update clinic_reception.visits set status = 'completed', closed_at = now() where id = vis; e := null; exception when others then e := sqlerrm; end;
  insert into dry(step, ok, actual) values ('71 the close adds the confirmed line to the bill of its service, once', e is null and pg_temp.inv(o2) = 100 + (pg_temp.line(w, names[5])->>'amount')::numeric and pg_temp.bal(it[5]) = 18
    and (select status from clinic_reception.nurse_supplies where id = (pg_temp.line(w, names[5])->>'id')::uuid) = 'added', e);
  r := pg_temp.say(ws, u[1], 'save', jsonb_build_object('appointment_id', ap, 'order_id', o1, 'location_id', st, 'token', gen_random_uuid(), 'lines', jsonb_build_array(jsonb_build_object('item_id', it[5], 'quantity', 1))));
  insert into dry(step, ok, actual) values ('72 nothing is recorded on a closed visit', r ? 'error', r->>'error');
  r := pg_temp.say(ws, u[4], 'settle', jsonb_build_object('id', pg_temp.line(w, names[4])->>'id')); r2 := pg_temp.say(ws, u[4], 'settle', jsonb_build_object('id', pg_temp.line(w, names[4])->>'id', 'note', 'حُدد السعر وبيع من الاستقبال'));
  insert into dry(step, ok, actual) values ('73 a parked line leaves the list only with a note', r ? 'error' and (r2->>'ok')::boolean and pg_temp.say(ws, u[4], 'parked')->'rows' = '[]', r->>'error');

  at := '80 a cancelled service';
  r := pg_temp.say(ws, u[1], 'save', jsonb_build_object('appointment_id', ap2, 'order_id', o3, 'location_id', st, 'token', gen_random_uuid(), 'lines', jsonb_build_array(jsonb_build_object('item_id', it[5], 'quantity', 1))));
  execute 'set local session_replication_role = replica'; update clinic_reception.orders set status = 'cancelled' where id = o3; execute 'set local session_replication_role = origin';
  w := pg_temp.say(ws, u[3], 'waiting', jsonb_build_object('visit_id', vis2)); r2 := pg_temp.say(ws, u[3], 'confirm', jsonb_build_object('visit_id', vis2, 'lines', jsonb_build_array(jsonb_build_object('id', pg_temp.line(w, names[5])->>'id', 'amount', pg_temp.line(w, names[5])->>'amount'))));
  insert into dry(step, ok, actual) values ('80 the service was cancelled: the line stays visible and is not added to nothing', not r ? 'error' and pg_temp.line(w, names[5])->>'order_status' = 'cancelled' and r2->>'error' like 'أُلغيت الخدمة%', coalesce(r->>'error', r2->>'error'));
  perform pg_temp.say(ws, u[3], 'refuse', jsonb_build_object('id', pg_temp.line(w, names[5])->>'id', 'reason', 'أُلغيت الخدمة'));

  at := '85 money';
  select coalesce(sum(x.debit - x.credit), 0) into cash1 from clinic_finance.lines x join clinic_finance.entries y on y.id = x.entry_id where y.created_by = any(a) and x.account like '11%' and x.account not in ('1122', '1131');
  insert into dry(step, ok, actual) select '85 no cash, drawer, safe or shift moved, and no payment was made', cash0 = cash1 and not exists (select 1 from clinic_reception.payments where patient_id = pat) and not exists (select 1 from clinic_finance.entries y where y.created_by = any(a) and y.shift_id is not null), (cash1 - cash0)::text;
  insert into dry(step, ok, actual) select '86 every amount on the two bills is in the books: bills less the services = the revenue entries', (select sum(amount) from clinic_reception.invoices where patient_id = pat) - 200 = (select sum(x.credit) from clinic_finance.lines x join clinic_finance.entries y on y.id = x.entry_id where y.created_by = a[3] and x.account = '4116'), null;
  insert into dry(step, ok, actual) select '87 who confirmed, how much and whose record it was are in the log', count(*) = 4, count(*)::text from clinic_reception.audit y where y.actor_id = a[3] and y.action = 'nurse_supply_confirm' and y.detail ? 'recorded_by';
exception when others then
  insert into dry(step, ok, actual) values ('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm);
end;
  execute 'set local session_replication_role = origin';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('clinic_reception.performer_exec', '', true);
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare d text := pg_get_functiondef('clinic_reception.visit_usage_full(uuid,text,jsonb)'::regprocedure);
  a1 text := $t$and m.source_id = od.id and m.kind = 'included') bom_cost$t$;
  b1 text := $t$and (m.source_id = od.id and (m.kind = 'included' or m.kind = 'sale' and clinic_reception.nurse_supplies_on())
                    or clinic_reception.nurse_supplies_on() and m.source_id in (select va.id from clinic_reception.visit_supply_adds va where va.order_id = od.id))) bom_cost$t$;
  b2 text := $t$
      if clinic_reception.nurse_supplies_on() and (exists (select 1 from clinic_reception.movements bm where bm.source_id = ord.id and bm.item_id = rx and bm.kind = 'sale')
           or exists (select 1 from clinic_reception.visit_supply_adds va where va.order_id = ord.id and va.item_id = rx)) then
        raise exception 'صنف «%» مسجل على هذه الخدمة من قبل. احذفه من القائمة حتى لا يُخصم مرتين.', it.name; end if;$t$;
begin
  if exists (select 1 from clinic_reception.nurse_supplies where status in ('waiting', 'confirmed', 'parked')) then raise exception 'توجد مستلزمات سجلها التمريض ولم تُراجَع بعد — لم يُرجَع أي شيء'; end if;
  if md5(d) <> '0049ebf972cf8f28db8f2aaebc9da542' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  execute replace(replace(d, b1, a1), b2, '');
  if md5(pg_get_functiondef('clinic_reception.visit_usage_full(uuid,text,jsonb)'::regprocedure)) <> 'd12109fcf1ee46fe28c59df84ef2a1ee' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
drop trigger nurse_supplies_at_close on clinic_reception.visits;
drop function public.nurse_supplies(uuid, text, jsonb);
drop function clinic_reception.nurse_supplies_at_close();
drop function clinic_reception.nurse_supply_post(clinic_reception.nurse_supplies);
drop function clinic_reception.nurse_supply_free(uuid, uuid, uuid);
drop function clinic_reception.nurse_supply_seen(uuid, uuid, uuid);
drop function clinic_reception.nurse_supply_kind(uuid, uuid);
drop function clinic_reception.nurse_supplies_on();
do $$ begin
  if exists (select 1 from clinic_reception.nurse_supplies) then
    execute 'create table clinic_reception.nurse_supplies_kept_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISS') || ' as select * from clinic_reception.nurse_supplies'; end if;
end $$;
do $$ declare t text; begin
  for t in select c.relname from pg_class c where c.relnamespace = 'clinic_reception'::regnamespace and c.relkind = 'r' and c.relname like 'nurse\_supplies\_kept\_%' loop
    execute format('alter table clinic_reception.%I enable row level security', t); execute format('revoke all on clinic_reception.%I from public, anon, authenticated', t); end loop;
end $$;
drop table clinic_reception.nurse_supplies;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< rollback <<<
insert into dry(step, ok, actual) select '90 after the rollback file: every function as it was', count(*) = 0, count(*) || ' different' from defs d left join pg_proc p on p.oid = d.oid where p.oid is null or d.h <> md5(pg_get_functiondef(d.oid));
insert into dry(step, ok, actual) select '91 … the new ones are gone, and what was recorded is kept in a closed copy', to_regclass('clinic_reception.nurse_supplies') is null and not exists (select 1 from pg_trigger where tgname = 'nurse_supplies_at_close')
  and not exists (select 1 from pg_proc p where p.proname ~ '^nurse_suppl(y|ies)') and exists (select 1 from pg_class c where c.relname like 'nurse\_supplies\_kept\_%' and c.relrowsecurity and not has_table_privilege('authenticated', c.oid, 'select')), null;
select step, case when ok then 'PASS' else 'FAIL' end result, actual from dry order by coalesce(ok, false), n;
rollback;
