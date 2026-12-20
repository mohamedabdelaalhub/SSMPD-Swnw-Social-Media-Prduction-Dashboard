-- «منع السعر صفر» — a patient-billable supply never goes out free or at 0.00 because its price fell to 0 (owner 2026-12-20, via the main
-- chat: «موافق ابني منع السعر صفر»; design docs/audits/2026-12-20-zero-price-guard-design.md).
-- How a price became 0: clinic_reception.sync_stock recomputes sale_price = greatest(highest cost, lot cost) × (1 + markup) → 0.00 for an
-- item with no lots / cost 0; clinic_reception.mirror_item_price copied that 0 back to public.inventory_items.current_sale_price; and
-- clinic_reception.item_billable() on a «غير شاملة» service answers sale_price > 0 → the item silently went out as 'included' (free).
-- Change — additive, no existing function body is edited:
--   Line 1 (never write 0 over a price): BEFORE UPDATE triggers that fire LAST on clinic_reception.items (zzzz_reception_price_keep) and
--     public.inventory_items (zzzz_inventory_price_keep): when a patient-billable item's price would go from > 0 to 0 / null — whatever
--     path writes it (sync_stock, the mirror, a catalog sync, an edit) — the previous price is kept and the attempt is logged in
--     clinic_reception.price_zero_events. A billable reception row with no previous price takes the inventory item's own sale price
--     (main chat 2026-12-20 after the live probe: 6 billable items sat at reception price 0 while their inventory price was set, no
--     receipt yet → the cost × margin formula gave 0); a one-time update applies it to those rows now (logged 'inventory_fallback').
--     A pharmacy ceiling (max_sale_price) below the old inventory price lets the 0 through (no override of it).
--     Free items (patient_billable = false) are untouched.
--   Line 2 (refuse billing at 0): BEFORE INSERT trigger on clinic_reception.movements (reception_price_missing_guard) — the one place
--     every supply of an order goes through (execute, «تنفيذ وتسجيل المستلزمات», «مستلزمات الزيارة» add): an issue ('sale' / 'included',
--     quantity < 0) of an item that the patient pays for on that service — clinic_reception.service_billing.billable for the service, else
--     the item's patient_billable — while its reception price is 0 / null is refused «سعر الصنف غير محدد — راجع المخزن». The whole execution
--     rolls back, so nothing is half done. Items marked free for the service, non-billable items, returns (quantity > 0), «بيع مستلزمات»
--     (it already refuses a price of 0) and every non-order movement are unchanged.
--   Line 3 (list, read-only): public.inventory_items_without_price() — the patient-billable items whose inventory or reception price is
--     0 / null, with the last purchase cost and the last zero event. Inventory manager / general manager / super admin
--     (clinic_reception.billing_editor()). No UI in this file (the card comes after the owner's mockup).
-- Rollback: supabase/rollbacks/20261220090000_zero_price_guard.rollback.sql — live dry-run: tests/zero-price-guard-live-rollback.sql
begin;
set local lock_timeout = '5s';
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
commit;
