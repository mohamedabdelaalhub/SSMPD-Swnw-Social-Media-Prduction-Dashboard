-- One source for an item's price and cost: the store (owner 2026-12-27, readiness plan item 8). راجعت قرارات المالك.
-- The fault. clinic_reception.sync_stock worked the price out again from the LOTS only: highest lot cost × (1 + markup).
--   * An item received WITHOUT a lot has no lot cost, so the result was 0; the zero-price guard then kept the first price for good, and the cost of its
--     «بدون تشغيلة» reception lot was written once, when the lot was created. Bought at 100 and later at 200, it was still sold at 125 with a cost of 100.
--   * The result was copied back over the store's own price (mirror_item_price), so the two sides could overwrite each other.
--   * Every reception item was rewritten on every «تنفيذ» / «تحصيل» / «إنهاء الزيارة», changed or not.
-- Now.
--   1. clinic_reception.items_from_store: sale price = public.inventory_items.current_sale_price (already the result of the store's own rules: markup, fixed
--      price, medicine, pharmacy ceiling, rounding); highest cost = clinic_finance.inventory_store_cost. Only rows that really change are written.
--   2. sync_stock: the old formula line is gone and calls (1); the cost of the no-lot lot follows the store's average (same formula as inventory_location_cost).
--   3. A price changed in the store reaches the reception at once (trigger), not only at the next execution.
--   4. The copy from the reception back to the store is off. What only that copy did moves INTO the store, same formula: a lot that enters outside a purchase
--      order (pharmacy purchase, reception receipt, opening file) and is dearer than every cost before it sets the price; a new markup on an item whose only
--      known cost is its lots sets the price.
-- Unchanged: fixed / markup / percent / medicine rules, the unit rounding, the ceiling, first expiry first, «سعر الصنف غير محدد — راجع المخزن», included items at
-- cost, offers, entity prices. Nothing already charged is touched: order lines, movements, invoices and sales carry their own price and cost.
--   5. Since 20261228180000 a purchase never changes the price of a SUPPLY that is waiting for approval. (4) respects it: a dearer lot of a supply that came by a purchase, or of a supply
--      that has a price, goes to the same approval list (supply_price_hold) and keeps its price. Medicines, pharmacy-price items and the first price of an opening file are as today.
-- NO PRICE CHANGES AT RELEASE. An item whose reception price differs from its store price at this moment keeps the reception price it has (clinic_reception.store_price_keep) until somebody
-- decides: a new price or an approval in the store ends it by itself, and clinic_reception.store_price_take(codes) ends it for the listed codes (closed to the screens: run it on the
-- owner's word; null = all). The list with old and new price: supabase/ops/20270103_item_price_change.READONLY.sql (before), select * from clinic_reception.store_price_keep (after).
-- Rollback: supabase/rollbacks/20270103220000_stock_price_one_source.rollback.sql — live dry-run: tests/stock-price-one-source-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ declare other text; begin
  if to_regclass('clinic_reception.store_price_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.sync_stock(uuid)') is null or to_regprocedure('clinic_reception.catalog_operation(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('clinic_finance.inventory_highest_purchase(uuid)') is null or to_regprocedure('clinic_reception.round_item_price(numeric,numeric)') is null
     or to_regprocedure('clinic_finance.supply_price_hold(uuid,numeric,numeric)') is null or to_regprocedure('clinic_prices.round_unit(numeric)') is null or to_regclass('clinic_reception.price_zero_events') is null
     or (select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'inventory_items'
          and column_name in ('pricing_kind', 'fixed_sale_price', 'max_sale_price', 'markup_percent')) <> 4 then raise exception 'ملفات أسعار الأصناف ناقصة — راجع الترتيب'; end if;
  -- «write only what changes» compares with the row these triggers leave: an unknown one has to be looked at first
  select string_agg(t.tgname, ', ') into other from pg_trigger t where t.tgrelid = 'clinic_reception.items'::regclass and not t.tgisinternal and t.tgenabled <> 'D' and (t.tgtype & 16) <> 0
    and t.tgname not in ('zz_reception_fixed_price', 'zzzz_reception_price_keep', 'zzzzz_reception_price_round', 'reception_item_price_bridge', 'items_billable_from_inventory', '_ro_wall', 'catalog_input_changed');
  if other is not null then raise exception 'على جدول الأصناف trigger مش محسوب هنا: %', other; end if;
end $$;

create table clinic_reception.store_price_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.store_price_saved_defs enable row level security;
revoke all on clinic_reception.store_price_saved_defs from public, anon, authenticated;

-- the items that keep the reception price they had when this file was applied, until somebody decides
create table clinic_reception.store_price_keep(item_id uuid primary key references public.inventory_items(id) on delete cascade, price numeric(14,2) not null, store_price numeric(14,2) not null, since timestamptz not null default now());
alter table clinic_reception.store_price_keep enable row level security;
revoke all on clinic_reception.store_price_keep from public, anon, authenticated;
insert into clinic_reception.store_price_keep(item_id, price, store_price)
  select i.id, rx.sale_price, s.price from clinic_reception.items rx join clinic_reception.workspaces w on w.id = rx.workspace_id and w.mode = 'live' join public.inventory_items i on i.id = rx.inventory_item_id
   cross join lateral (select clinic_reception.round_item_price(i.current_sale_price, i.max_sale_price)::numeric(14,2) price) s
   where rx.sale_price is distinct from s.price and not (s.price <= 0 and rx.patient_billable and rx.sale_price > 0);

-- the highest cost the store knows for an item: its purchase receipts and its lots
create function clinic_finance.inventory_store_cost(p_item uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(greatest(clinic_finance.inventory_highest_purchase(p_item), (select max(l.unit_cost) from public.inventory_lots l where l.item_id = p_item)), 0)
$$;
revoke all on function clinic_finance.inventory_store_cost(uuid) from public, anon, authenticated;

-- the cost of an item's stock that has no lot: the store's average of what is left; nothing left = the average of what was received
create function clinic_finance.inventory_unlotted_cost(p_item uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select round(greatest(0, coalesce(case when sum(m.quantity_delta) > 0 then sum(m.quantity_delta * m.unit_cost) / sum(m.quantity_delta) end,
           sum(m.quantity_delta * m.unit_cost) filter (where m.quantity_delta > 0) / nullif(sum(m.quantity_delta) filter (where m.quantity_delta > 0), 0), 0)), 4)
    from public.inventory_movements m where m.item_id = p_item and m.lot_id is null
$$;
revoke all on function clinic_finance.inventory_unlotted_cost(uuid) from public, anon, authenticated;

-- 1. the reception row = the store's price and cost; one item, or every linked item of the workspace
create function clinic_reception.items_from_store(p_workspace uuid, p_item uuid default null) returns void
language sql volatile security definer set search_path = pg_catalog, public as $$
  update clinic_reception.items rx set highest_cost = s.cost, sale_price = s.price
    from public.inventory_items i
   cross join lateral (select clinic_finance.inventory_store_cost(i.id)::numeric(14,4) cost, coalesce((select k.price from clinic_reception.store_price_keep k where k.item_id = i.id), clinic_reception.round_item_price(i.current_sale_price, i.max_sale_price)::numeric(14,2)) price) s
   where rx.workspace_id = p_workspace and (p_item is null or rx.id = p_item) and i.id = rx.inventory_item_id
     and (rx.highest_cost is distinct from s.cost
       or rx.sale_price is distinct from s.price
          -- no price in the store for a billable item: the zero-price guard keeps the old one and logs it; once logged it is not written again
          and not (s.price <= 0 and rx.patient_billable and rx.sale_price > 0 and exists (select 1 from clinic_reception.price_zero_events e
                    where e.reception_item_id = rx.id and e.source = 'reception_items' and e.kept_price = rx.sale_price)))
$$;
revoke all on function clinic_reception.items_from_store(uuid, uuid) from public, anon, authenticated;
create function clinic_reception.store_price_take(p_codes text[] default null) returns integer
language plpgsql volatile security definer set search_path = pg_catalog, public as $$
declare n integer;
begin
  delete from clinic_reception.store_price_keep k using public.inventory_items i where i.id = k.item_id and (p_codes is null or i.sku = any(p_codes) or i.id::text = any(p_codes));
  get diagnostics n = row_count;
  perform clinic_reception.items_from_store(w.id) from clinic_reception.workspaces w where w.mode = 'live';
  return n;
end $$;
revoke all on function clinic_reception.store_price_take(text[]) from public, anon, authenticated;

-- 2. the two places that held the old formula
do $do$
declare d text; n int; r record;
begin
  for r in select * from (values
    ('clinic_reception.sync_stock(uuid)', 1,
     $a$coalesce((select round(sum(m2.quantity_delta*m2.unit_cost)/nullif(sum(m2.quantity_delta),0),4) from public.inventory_movements m2
                       where m2.item_id=rx.inventory_item_id and m2.lot_id is null and m2.quantity_delta>0),0) unit_cost$a$,
     $b$clinic_finance.inventory_unlotted_cost(rx.inventory_item_id) unit_cost$b$),
    ('clinic_reception.sync_stock(uuid)', 2,
     $a$null,greatest(x.unit_cost,0),null,now(),true);
  end if;$a$,
     $b$null,greatest(x.unit_cost,0),null,now(),true);
  else
   -- the cost follows the store (20270103220000); movements already written keep their own cost
   update clinic_reception.lots set unit_cost=x.unit_cost where id=l and unit_cost is distinct from x.unit_cost::numeric(14,4);
  end if;$b$),
    ('clinic_reception.sync_stock(uuid)', 3,
     $a$ -- Highest purchase cost is a pricing reference, not a retrospective cost revaluation.
 update clinic_reception.items rx set highest_cost=greatest(rx.highest_cost,coalesce((select max(unit_cost) from public.inventory_lots where item_id=rx.inventory_item_id),0)),sale_price=round(greatest(rx.highest_cost,coalesce((select max(unit_cost) from public.inventory_lots where item_id=rx.inventory_item_id),0))*(1+rx.markup/100),2) where rx.workspace_id=p_workspace and rx.inventory_item_id is not null;$a$,
     $b$ -- price and highest cost are the store's own (20270103220000); a pricing reference, not a retrospective cost revaluation
 perform clinic_reception.items_from_store(p_workspace);$b$),
    ('clinic_reception.catalog_operation(uuid,text,jsonb,uuid)', 1,
     $a$   update clinic_reception.items set highest_cost=current_cost,sale_price=round(current_cost*(1+markup/100),2) where id=item.id;$a$,
     $b$   -- an item of the real store takes the store's price (20270103220000); the practice workspace has no store behind it
   if item.inventory_item_id is not null then perform clinic_reception.items_from_store(p_workspace,item.id);
   else update clinic_reception.items set highest_cost=current_cost,sale_price=round(current_cost*(1+markup/100),2) where id=item.id;end if;$b$)
    ) x(f, k, a, b) order by f, k loop
    d := pg_get_functiondef(r.f::regprocedure);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'السطر رقم % في % لقيته % مرة — راجع', r.k, r.f, n; end if;
    insert into clinic_reception.store_price_saved_defs(name, def) values (r.f, d) on conflict (name) do nothing;
    execute replace(d, r.a, r.b);
  end loop;
  update clinic_reception.store_price_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = s.name::regprocedure);
end $do$;

-- 3. a price changed in the store reaches the reception at once. A row somebody holds at that moment is skipped: the next sync_stock brings it
create function clinic_reception.store_price_follow() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p numeric(14,2) := clinic_reception.round_item_price(new.current_sale_price, new.max_sale_price);
begin
  delete from clinic_reception.store_price_keep where item_id = new.id;   -- a price was decided in the store
  update clinic_reception.items set sale_price = p
   where id in (select rx.id from clinic_reception.items rx join clinic_reception.workspaces w on w.id = rx.workspace_id and w.mode = 'live'
                 where rx.inventory_item_id = new.id and rx.sale_price is distinct from p for update of rx skip locked);
  return null;
end $$;
revoke all on function clinic_reception.store_price_follow() from public, anon, authenticated;
create trigger reception_store_price_follow after update on public.inventory_items
  for each row when ((old.current_sale_price, old.pricing_kind, old.fixed_sale_price, old.max_sale_price) is distinct from (new.current_sale_price, new.pricing_kind, new.fixed_sale_price, new.max_sale_price)) execute function clinic_reception.store_price_follow();

-- 4. no copy back from the reception; the two effects only it had are the store's own now
insert into clinic_reception.store_price_saved_defs(name, def)
  select 'trigger', pg_get_triggerdef(t.oid) from pg_trigger t where t.tgrelid = 'clinic_reception.items'::regclass and t.tgname = 'reception_item_price_bridge';
do $$ begin if not exists (select 1 from clinic_reception.store_price_saved_defs where name = 'trigger') then raise exception 'reception_item_price_bridge مش موجود — راجع'; end if; end $$;
drop trigger reception_item_price_bridge on clinic_reception.items;

create function clinic_finance.inventory_price_new_lot() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare c numeric; prev numeric; p numeric(14,2); i public.inventory_items%rowtype;
begin
  if exists (select 1 from public.inventory_movements m where m.lot_id = new.lot_id and m.id <> new.id) then return null; end if;   -- only the lot's first entry
  select l.unit_cost into c from public.inventory_lots l where l.id = new.lot_id;
  prev := greatest(clinic_finance.inventory_highest_purchase(new.item_id), (select max(l.unit_cost) from public.inventory_lots l where l.item_id = new.item_id and l.id <> new.lot_id));
  if coalesce(c, 0) <= 0 or c <= prev then return null; end if;
  select * into i from public.inventory_items where id = new.item_id for update;
  if not found or i.pricing_kind = 'fixed' then return null; end if;
  if i.pricing_kind = 'supply' and i.max_sale_price is null and (new.movement_type = 'receipt' or i.current_sale_price > 0) then
    -- the urgent pharmacy purchase is put on the approval list by its own trigger
    if new.reference_type is distinct from 'pharmacy_purchase' then perform clinic_finance.supply_price_hold(i.id, c, new.quantity_delta); end if;
    return null;
  end if;
  p := clinic_reception.round_item_price(round(c * (1 + i.markup_percent / 100), 2), i.max_sale_price);
  if p is distinct from i.current_sale_price then
    if new.created_by is not null then
      insert into public.inventory_price_history(item_id, previous_price, new_price, previous_markup, new_markup, changed_by)
        values (i.id, i.current_sale_price, p, i.markup_percent, i.markup_percent, new.created_by);
    end if;
    update public.inventory_items set current_sale_price = p, updated_at = now() where id = i.id;
  end if;
  return null;
end $$;
revoke all on function clinic_finance.inventory_price_new_lot() from public, anon, authenticated;
create trigger inventory_price_new_lot after insert on public.inventory_movements
  for each row when (new.lot_id is not null and new.quantity_delta > 0 and new.movement_type in ('receipt', 'opening_balance', 'count_adjustment') and new.reference_type is distinct from 'purchase')
  execute function clinic_finance.inventory_price_new_lot();

-- fires after the medicine and standard-markup triggers and before the fixed price (name order)
create function clinic_finance.inventory_unpurchased_markup() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare c numeric;
begin
  if new.markup_percent is distinct from old.markup_percent and new.current_sale_price is not distinct from old.current_sale_price and new.pricing_kind <> 'fixed'
     and clinic_finance.inventory_highest_purchase(new.id) is null then
    c := clinic_finance.inventory_store_cost(new.id);
    if c > 0 then new.current_sale_price := round(c * (1 + new.markup_percent / 100), 2); end if;
  end if;
  return new;
end $$;
revoke all on function clinic_finance.inventory_unpurchased_markup() from public, anon, authenticated;
create trigger inventory_unpurchased_markup before update on public.inventory_items
  for each row execute function clinic_finance.inventory_unpurchased_markup();

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
