-- Live dry-run of 20261220090000_zero_price_guard («منع السعر صفر») — ONE transaction ending in ROLLBACK: nothing kept. As postgres, with
-- THROWAWAY actors (su super_admin, pu page_manager — refused) and THROWAWAY items (rolled back) in the first live reception workspace.
-- An existing order of that workspace is used only as the movement's source; every movement insert here is expected to FAIL (refused by
-- the guard, or by the lot foreign key / not-null right after it), so no stock moves even inside the transaction.
-- 00 body applied · 01b/01c a billable reception row at 0 takes its inventory price (one-time + insert) · 01 reception price of a billable item: 15 → 0 is kept at 15 and logged · 02 a free item can go to 0 · 03 inventory
-- price of a billable item: 0 is refused the same way · 04 the real sync_stock (no lots → formula 0) keeps 15 · 05 issue of a billable
-- item at price 0 on an order → «سعر الصنف غير محدد — راجع المخزن»; free item, item marked free for the service, a return → not refused
-- by the guard; an item marked billable for the service at 0 → refused · 06 «أصناف بدون سعر»: su sees the throwaway item, pu refused ·
-- 07 the rollback block (verbatim) drops everything. No names printed.
begin;
set local statement_timeout = '120s';
create temp table zp_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table zp_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare u uuid; a uuid; k text; w uuid; o record; loc uuid;
begin
  foreach k in array array['su', 'pu'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (u, 'authenticated', 'authenticated', 'zp-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (u, 'zp-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', 'تجربة (rollback) ' || k,
              case k when 'su' then 'super_admin' else 'page_manager' end, true) returning id into a;
    insert into zp_ctx values (k, u), (k || '_a', a);
  end loop;
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  if w is null then raise exception 'no live reception workspace'; end if;
  select id, service_id into o from clinic_reception.orders where workspace_id = w and service_id is not null order by created_at desc limit 1;
  if o.id is null then raise exception 'no order in the live workspace'; end if;
  select id into loc from clinic_reception.locations where workspace_id = w order by id limit 1;
  insert into zp_ctx values ('w', w), ('order', o.id), ('svc', o.service_id), ('loc', loc);
end $pre$;
do $$ begin
  if to_regclass('clinic_reception.price_zero_events') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.billing_editor()') is null or to_regclass('clinic_reception.service_billing') is null
     or to_regclass('clinic_reception.visit_supply_adds') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'items' and column_name = 'patient_billable') then
    raise exception 'طبّق «المستلزمات في الخدمة» (20261125200000) الأول'; end if;
end $$;
-- >>> body >>>
create table clinic_reception.price_zero_events(
  id bigserial primary key,
  at timestamptz not null default now(),
  source text not null check (source in ('reception_items', 'inventory_items', 'inventory_fallback')),
  inventory_item_id uuid,
  reception_item_id uuid,
  kept_price numeric(14,2) not null,
  attempted_price numeric(14,2),
  actor_id uuid);
create index price_zero_events_item on clinic_reception.price_zero_events(inventory_item_id, at desc);
alter table clinic_reception.price_zero_events enable row level security;
revoke all on clinic_reception.price_zero_events from public, anon, authenticated;
revoke all on sequence clinic_reception.price_zero_events_id_seq from public, anon, authenticated;

-- Line 1a: the reception price of a billable item never becomes 0 / null while a price is known: the previous price, else the inventory
-- item's own sale price (the price the store set — used when the item has no lots / cost yet, so the cost × margin formula gives 0)
create function clinic_reception.price_keep_reception() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare prev numeric := case when tg_op = 'UPDATE' then coalesce(old.sale_price, 0) else 0 end; inv numeric;
begin
  if coalesce(new.patient_billable, false) and coalesce(new.sale_price, 0) <= 0 then
    if prev > 0 then
      insert into clinic_reception.price_zero_events(source, inventory_item_id, reception_item_id, kept_price, attempted_price, actor_id)
        values ('reception_items', new.inventory_item_id, new.id, prev, new.sale_price, public.my_admin_id());
      new.sale_price := prev;
    else
      select i.current_sale_price into inv from public.inventory_items i where i.id = new.inventory_item_id;
      if coalesce(inv, 0) > 0 then
        insert into clinic_reception.price_zero_events(source, inventory_item_id, reception_item_id, kept_price, attempted_price, actor_id)
          values ('inventory_fallback', new.inventory_item_id, new.id, inv, new.sale_price, public.my_admin_id());
        new.sale_price := inv;
      end if;
    end if;
  end if;
  return new;
end $$;
revoke all on function clinic_reception.price_keep_reception() from public, anon, authenticated;
create trigger zzzz_reception_price_keep before insert or update on clinic_reception.items
  for each row execute function clinic_reception.price_keep_reception();

-- Line 1b: the same on the inventory item (the mirror, a catalog sync or an edit); a pharmacy ceiling below the old price wins
create function clinic_reception.price_keep_inventory() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare cap numeric := nullif(to_jsonb(new)->>'max_sale_price', '')::numeric;
begin
  if coalesce((to_jsonb(new)->>'patient_billable')::boolean, false) and coalesce(new.current_sale_price, 0) <= 0
     and coalesce(old.current_sale_price, 0) > 0 and (cap is null or old.current_sale_price <= cap) then
    insert into clinic_reception.price_zero_events(source, inventory_item_id, kept_price, attempted_price, actor_id)
      values ('inventory_items', new.id, old.current_sale_price, new.current_sale_price, public.my_admin_id());
    new.current_sale_price := old.current_sale_price;
  end if;
  return new;
end $$;
revoke all on function clinic_reception.price_keep_inventory() from public, anon, authenticated;
create trigger zzzz_inventory_price_keep before update on public.inventory_items
  for each row execute function clinic_reception.price_keep_inventory();

-- Line 2: does the patient pay for this item on this service while it has no price?
create function clinic_reception.supply_price_missing(p_service uuid, p_item uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select coalesce(i.sale_price, 0) <= 0
                          and coalesce((select b.billable from clinic_reception.service_billing b where b.service_id = p_service and b.item_id = p_item),
                                       i.patient_billable, false)
                     from clinic_reception.items i where i.id = p_item), false)
$$;
revoke all on function clinic_reception.supply_price_missing(uuid, uuid) from public, anon, authenticated;

create function clinic_reception.price_missing_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare svc uuid; nm text;
begin
  if new.kind not in ('sale', 'included') or new.quantity >= 0 or new.source_id is null then return new; end if;
  select o.service_id into svc from clinic_reception.orders o where o.id = new.source_id;
  if svc is null then
    select o.service_id into svc from clinic_reception.visit_supply_adds a join clinic_reception.orders o on o.id = a.order_id where a.id = new.source_id;
  end if;
  if svc is not null and clinic_reception.supply_price_missing(svc, new.item_id) then
    select i.name into nm from clinic_reception.items i where i.id = new.item_id;
    raise exception 'سعر الصنف غير محدد — راجع المخزن («%»)', coalesce(nm, 'صنف')
      using errcode = '23514', hint = 'price_missing';
  end if;
  return new;
end $$;
revoke all on function clinic_reception.price_missing_guard() from public, anon, authenticated;
create trigger reception_price_missing_guard before insert on clinic_reception.movements
  for each row execute function clinic_reception.price_missing_guard();

-- one-time: billable reception rows already at 0 take their inventory sale price (the trigger above does it and logs each one;
-- live probe 2026-12-20: 6 items, inventory price set, no receipt yet)
update clinic_reception.items rx set sale_price = 0
 where rx.patient_billable and coalesce(rx.sale_price, 0) <= 0
   and exists (select 1 from public.inventory_items i where i.id = rx.inventory_item_id and coalesce(i.current_sale_price, 0) > 0);

-- Line 3: read-only list «أصناف بدون سعر»
create function public.inventory_items_without_price() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null or not clinic_reception.billing_editor() then
    raise exception 'قائمة «أصناف بدون سعر» لمسؤول المخزن' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(r order by r->>'name') from (
    select jsonb_build_object('id', i.id, 'sku', i.sku, 'name', i.name, 'price', i.current_sale_price,
             'reception_price', (select min(rx.sale_price) from clinic_reception.items rx where rx.inventory_item_id = i.id),
             'last_cost', (select max(l.unit_cost) from public.inventory_lots l where l.item_id = i.id),
             'last_zero_at', (select max(e.at) from clinic_reception.price_zero_events e where e.inventory_item_id = i.id)) r
      from public.inventory_items i
     where i.active and coalesce((to_jsonb(i)->>'patient_billable')::boolean, false)
       and (coalesce(i.current_sale_price, 0) <= 0
            or exists (select 1 from clinic_reception.items rx where rx.inventory_item_id = i.id and coalesce(rx.sale_price, 0) <= 0))) s), '[]'::jsonb);
end $$;
revoke all on function public.inventory_items_without_price() from public, anon;
grant execute on function public.inventory_items_without_price() to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
create function pg_temp.zp(k text) returns uuid language sql as $f$ select vv::uuid from zp_ctx where kk = k $f$;
create function pg_temp.zp_as(k text, q text) returns jsonb language plpgsql as $f$
declare u text := (select vv from zp_ctx where kk = k); v jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin execute q into v; exception when others then v := jsonb_build_object('error', left(sqlerrm, 200)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
-- a throwaway inventory item + its reception row in the live workspace
create function pg_temp.zp_item(tag text, billable boolean, price numeric) returns void language plpgsql as $f$
declare ii uuid; rx uuid;
begin
  insert into public.inventory_items(name, category, base_unit, markup_percent, current_sale_price, patient_billable, track_lots, pending_review, created_by)
    values ('تجربة سعر صفر (rollback) ' || tag, 'تجربة (rollback)', 'قطعة', 0, price, billable, false, false, pg_temp.zp('su_a')) returning id into ii;
  insert into clinic_reception.items(workspace_id, code, name, unit, markup, sale_price, inventory_item_id)
    values (pg_temp.zp('w'), 'ZP-DRYRUN-' || tag || '-' || left(ii::text, 8), 'تجربة سعر صفر (rollback) ' || tag, 'قطعة', 0, price, ii) returning id into rx;
  insert into zp_ctx values (tag || '_inv', ii), (tag, rx);
end $f$;
-- one issue movement from the order; returns the error text ('' when it would have been inserted — it never should be)
create function pg_temp.zp_issue(tag text, qty numeric) returns text language plpgsql as $f$
begin
  insert into clinic_reception.movements(workspace_id, item_id, location_id, lot_id, kind, quantity, unit_cost, source_id, actor_id)
    values (pg_temp.zp('w'), pg_temp.zp(tag), pg_temp.zp('loc'), gen_random_uuid(), 'sale', qty, 0, pg_temp.zp('order'), pg_temp.zp('su_a'));
  return '';
exception when others then return sqlerrm;
end $f$;
insert into zp_res(chk, ok, detail) select '00 body applied', to_regclass('clinic_reception.price_zero_events') is not null
  and (select count(*) from pg_trigger where tgname in ('zzzz_reception_price_keep', 'zzzz_inventory_price_keep', 'reception_price_missing_guard') and not tgisinternal) = 3,
  'table + 3 triggers';
do $$ begin perform pg_temp.zp_item('b15', true, 15); perform pg_temp.zp_item('f15', false, 15); perform pg_temp.zp_item('b0', true, 0);
  perform pg_temp.zp_item('f0', false, 0); end $$;
update clinic_reception.items set sale_price = 0 where id = pg_temp.zp('b15');
insert into zp_res(chk, ok, detail) select '01 billable reception price 15 → 0 is kept + logged',
  (select sale_price from clinic_reception.items where id = pg_temp.zp('b15')) = 15
  and exists (select 1 from clinic_reception.price_zero_events where reception_item_id = pg_temp.zp('b15') and kept_price = 15),
  'price ' || (select sale_price from clinic_reception.items where id = pg_temp.zp('b15'))
  || ' · inventory ' || (select current_sale_price from public.inventory_items where id = pg_temp.zp('b15_inv'));
insert into zp_res(chk, ok, detail) select '01b one-time: billable reception rows at 0 with an inventory price left at 0', 'info' is not null
  and not exists (select 1 from clinic_reception.items rx join public.inventory_items i on i.id = rx.inventory_item_id
                   where rx.patient_billable and rx.sale_price <= 0 and coalesce(i.current_sale_price, 0) > 0),
  (select count(*) from clinic_reception.price_zero_events where source = 'inventory_fallback') || ' rows took their inventory price';
do $$ declare ii uuid; rx uuid; begin
  insert into public.inventory_items(name, category, base_unit, markup_percent, current_sale_price, patient_billable, track_lots, pending_review, created_by)
    values ('تجربة سعر صفر (rollback) fb', 'تجربة (rollback)', 'قطعة', 0, 25, true, false, false, pg_temp.zp('su_a')) returning id into ii;
  insert into clinic_reception.items(workspace_id, code, name, unit, markup, sale_price, inventory_item_id)
    values (pg_temp.zp('w'), 'ZP-DRYRUN-fb-' || left(ii::text, 8), 'تجربة سعر صفر (rollback) fb', 'قطعة', 0, 0, ii) returning id into rx;
  insert into zp_ctx values ('fb', rx);
end $$;
insert into zp_res(chk, ok, detail) select '01c billable reception row at 0 takes the inventory price 25',
  (select sale_price from clinic_reception.items where id = pg_temp.zp('fb')) = 25,
  'price ' || (select sale_price from clinic_reception.items where id = pg_temp.zp('fb'));
update clinic_reception.items set sale_price = 0 where id = pg_temp.zp('f15');
insert into zp_res(chk, ok, detail) select '02 free item may go to 0', (select sale_price from clinic_reception.items where id = pg_temp.zp('f15')) = 0, 'unchanged rule';
update public.inventory_items set current_sale_price = 0 where id = pg_temp.zp('b15_inv');
insert into zp_res(chk, ok, detail) select '03 billable inventory price → 0 is kept + logged',
  (select current_sale_price from public.inventory_items where id = pg_temp.zp('b15_inv')) = 15
  and exists (select 1 from clinic_reception.price_zero_events where source = 'inventory_items' and inventory_item_id = pg_temp.zp('b15_inv')),
  'inventory ' || (select current_sale_price from public.inventory_items where id = pg_temp.zp('b15_inv'));
do $$ begin perform clinic_reception.sync_stock(pg_temp.zp('w')); end $$;
insert into zp_res(chk, ok, detail) select '04 the real sync_stock (no lots → formula 0) keeps 15',
  (select sale_price from clinic_reception.items where id = pg_temp.zp('b15')) = 15,
  'price ' || (select sale_price from clinic_reception.items where id = pg_temp.zp('b15')) || ' · events '
  || (select count(*) from clinic_reception.price_zero_events where inventory_item_id = pg_temp.zp('b15_inv'));
insert into zp_res(chk, ok, detail) select '05a billable item at 0 on an order → refused', e like 'سعر الصنف غير محدد — راجع المخزن%', left(e, 120)
  from (select pg_temp.zp_issue('b0', -1) e) x;
insert into zp_res(chk, ok, detail) select '05b free item at 0 → not refused by the guard', e not like 'سعر الصنف غير محدد%', left(e, 80)
  from (select pg_temp.zp_issue('f0', -1) e) x;
insert into zp_res(chk, ok, detail) select '05c return (quantity > 0) of the billable item → not refused by the guard', e not like 'سعر الصنف غير محدد%', left(e, 80)
  from (select pg_temp.zp_issue('b0', 1) e) x;
insert into clinic_reception.service_billing(workspace_id, service_id, item_id, billable, updated_by)
  values (pg_temp.zp('w'), pg_temp.zp('svc'), pg_temp.zp('b0'), false, pg_temp.zp('su_a')),
         (pg_temp.zp('w'), pg_temp.zp('svc'), pg_temp.zp('f0'), true, pg_temp.zp('su_a'));
insert into zp_res(chk, ok, detail) select '05d billable item marked free for this service → not refused', e not like 'سعر الصنف غير محدد%', left(e, 80)
  from (select pg_temp.zp_issue('b0', -1) e) x;
insert into zp_res(chk, ok, detail) select '05e free item marked billable for this service at 0 → refused', e like 'سعر الصنف غير محدد — راجع المخزن%', left(e, 120)
  from (select pg_temp.zp_issue('f0', -1) e) x;
insert into zp_res(chk, ok, detail) select '06a su: «أصناف بدون سعر» lists the throwaway billable item',
  coalesce(v @> jsonb_build_array(jsonb_build_object('id', pg_temp.zp('b0_inv'))), false)
  and not coalesce(v @> jsonb_build_array(jsonb_build_object('id', pg_temp.zp('f0_inv'))), false),
  coalesce(v->>'error', jsonb_array_length(v) || ' items')
  from (select pg_temp.zp_as('su', 'select public.inventory_items_without_price()') v) x;
insert into zp_res(chk, ok, detail) select '06b pu refused', coalesce(v->>'error', '') like '%لمسؤول المخزن%', coalesce(v->>'error', 'NOT refused')
  from (select pg_temp.zp_as('pu', 'select public.inventory_items_without_price()') v) x;
-- 07 the rollback block, verbatim
drop trigger if exists zzzz_reception_price_keep on clinic_reception.items;
drop trigger if exists zzzz_inventory_price_keep on public.inventory_items;
drop trigger if exists reception_price_missing_guard on clinic_reception.movements;
drop function if exists public.inventory_items_without_price();
drop function if exists clinic_reception.price_missing_guard();
drop function if exists clinic_reception.supply_price_missing(uuid, uuid);
drop function if exists clinic_reception.price_keep_inventory();
drop function if exists clinic_reception.price_keep_reception();
drop table if exists clinic_reception.price_zero_events;
notify pgrst, 'reload schema';
insert into zp_res(chk, ok, detail) select '07 rollback block drops everything',
  to_regclass('clinic_reception.price_zero_events') is null and to_regprocedure('public.inventory_items_without_price()') is null
  and not exists (select 1 from pg_trigger where tgname in ('zzzz_reception_price_keep', 'zzzz_inventory_price_keep', 'reception_price_missing_guard')),
  'gone';
insert into zp_res(chk, ok, detail) select '999 all checks ok', bool_and(ok), count(*) filter (where not ok) || ' failed' from zp_res;
select chk, ok, detail from zp_res order by n;
rollback;
