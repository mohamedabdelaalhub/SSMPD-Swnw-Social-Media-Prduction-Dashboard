-- Live dry-run of 20270103220000_stock_price_one_source.sql. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. No name is read out: counts only.
-- It first runs today's stock copy, so every later difference comes from the file alone. Two invented items (no patient, no invoice) are added inside the transaction.
-- It holds the stock items for some seconds: run it when the reception is quiet. Output: ONE table, FAILURES FIRST. The kinds are those of
-- supabase/ops/20270103_item_price_change.READONLY.sql, which gives the item codes. tests/stock-price-one-source-sql.cjs fails if a body differs from the files.
begin isolation level repeatable read;   -- what others save meanwhile does not count as a difference; «could not serialize» = run it again
savepoint one_source_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
set local lock_timeout = '5s';
set local statement_timeout = '120s';
create temp table dry(step text, ok boolean, actual text);
create temp table ctx as select w.id ws, (select a.id from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.id limit 1) me from clinic_reception.workspaces w where w.mode = 'live';
do $$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', a.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', a.user_id::text, true) from ctx c join public.admins a on a.id = c.me;
  if (select count(*) from ctx) <> 1 or public.my_admin_id() is null then raise exception 'live workspace or acting account not found'; end if;
end $$;
-- today's stock copy first
do $$ begin perform clinic_reception.sync_stock((select ws from ctx)); end $$;
create function pg_temp.acl(p_fn text) returns text language sql as $f$ select coalesce(string_agg(x.g, ', ' order by x.g), '') from (select coalesce(r.rolname, 'PUBLIC') || ':' || e.privilege_type || case when e.is_grantable then '*' else '' end g
  from pg_proc f cross join lateral aclexplode(coalesce(f.proacl, acldefault('f', f.proowner))) e left join pg_roles r on r.oid = e.grantee where f.oid = p_fn::regprocedure) x $f$;
create temp table was_fn as select f, md5(pg_get_functiondef(f::regprocedure)) d, pg_temp.acl(f) a from unnest(array['clinic_reception.sync_stock(uuid)', 'clinic_reception.catalog_operation(uuid,text,jsonb,uuid)']) f;
create temp table was_tr as select string_agg(pg_get_triggerdef(t.oid), E'\n' order by t.tgrelid::regclass::text, t.tgname) d from pg_trigger t
  where not t.tgisinternal and t.tgrelid in ('clinic_reception.items'::regclass, 'public.inventory_items'::regclass, 'public.inventory_movements'::regclass);
-- what must not move: rows already written, and the store's own prices
create function pg_temp.fingerprint() returns table(t text, n bigint, h text) language plpgsql as $f$ declare x text; begin
  foreach x in array array['clinic_reception.orders', 'clinic_reception.visits', 'clinic_reception.invoices', 'clinic_reception.allocations', 'clinic_reception.movements', 'clinic_reception.supply_sales',
      'clinic_reception.supply_sale_lines', 'clinic_reception.patient_supplies', 'clinic_reception.visit_supply_adds', 'clinic_finance.entries', 'clinic_finance.lines', 'clinic_finance.invoices', 'clinic_finance.bill_items',
      'public.inventory_movements', 'public.inventory_lots', 'public.inventory_price_history', 'public.inventory_items'] loop
    return query execute format('select %L::text, count(*), coalesce(md5(string_agg(md5(r::text), '''' order by md5(r::text))), '''') from %s r', x, x);
  end loop; end $f$;
create temp table was_rows as select * from pg_temp.fingerprint();
create temp table was_item as select rx.id, rx.sale_price, rx.highest_cost from clinic_reception.items rx, ctx c where rx.workspace_id = c.ws;
-- the list the owner sees before the file
create temp table expected as
with base as (
  select i.id, coalesce(nullif(i.sku, ''), left(i.id::text, 8)) code, i.pricing_kind, i.max_sale_price cap, i.current_sale_price store, i.fixed_sale_price fixed,
         rx.sale_price held, rx.highest_cost held_cost, rx.markup, rx.patient_billable flagged,
         (select max(l.unit_cost) from public.inventory_lots l where l.item_id = i.id) lot_cost, clinic_finance.inventory_highest_purchase(i.id) bought,
         (select coalesce(sum(m.quantity_delta), 0) from public.inventory_movements m where m.item_id = i.id) on_hand
    from clinic_reception.items rx join clinic_reception.workspaces w on w.id = rx.workspace_id and w.mode = 'live' join public.inventory_items i on i.id = rx.inventory_item_id
   where i.active
), calc as (
  select b.*, case when b.pricing_kind = 'fixed' and b.fixed is not null then b.fixed else round(greatest(b.held_cost, coalesce(b.lot_cost, 0)) * (1 + b.markup / 100), 2) end f from base b
), price as (
  select c.*, clinic_reception.round_item_price(case when c.f > 0 or not c.flagged then c.f when c.held > 0 then c.held else c.store end, c.cap)::numeric(14,2) price_today,
         case when clinic_reception.round_item_price(c.store, c.cap) <= 0 and c.flagged and c.held > 0 then c.held else clinic_reception.round_item_price(c.store, c.cap) end::numeric(14,2) price_after
    from calc c
), kinds as (
  select p.*, case
      when p.price_today <= 0 then '1 not charged today (price 0 in the reception), has a price in the store: starts to be charged on a service that does not include supplies'
      when p.price_after <= 0 then '2 charged today, no price in the store: stops being charged'
      when p.lot_cost is null then '3 no lot: the reception kept an older price'
      when p.lot_cost > coalesce(p.bought, 0) then '4 has lots: a lot dearer than every purchase order (opening file / pharmacy)'
      else '5 has lots: the price was typed or set in the store after the last purchase' end kind
    from price p where p.price_today is distinct from p.price_after)
select id, kind, price_today, price_after from kinds;
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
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
-- >>> END migration body <<<
insert into dry select 'applying the file alone changes no price', count(*) = 0, count(*) || ' changed' from was_item w join clinic_reception.items rx on rx.id = w.id where (rx.sale_price, rx.highest_cost) is distinct from (w.sale_price, w.highest_cost);
insert into dry select 'the new functions and the saved bodies are closed to clients', bool_and(not has_function_privilege('anon', f, 'execute') and not has_function_privilege('authenticated', f, 'execute'))
  and not has_table_privilege('authenticated', 'clinic_reception.store_price_saved_defs', 'select,insert,update,delete') and not has_table_privilege('anon', 'clinic_reception.store_price_saved_defs', 'select,insert,update,delete') and not has_table_privilege('authenticated', 'clinic_reception.store_price_keep', 'select,insert,update,delete'), null
  from unnest(array['clinic_reception.items_from_store(uuid,uuid)','clinic_reception.store_price_follow()','clinic_finance.inventory_store_cost(uuid)','clinic_finance.inventory_unlotted_cost(uuid)','clinic_finance.inventory_price_new_lot()','clinic_finance.inventory_unpurchased_markup()','clinic_reception.store_price_take(text[])']) f;
insert into dry select 'the two changed functions keep their grants', bool_and(w.a = pg_temp.acl(w.f)), null from was_fn w;
-- the first stock copy with the file: the listed items keep the price they have
do $$ begin perform clinic_reception.sync_stock((select ws from ctx)); end $$;
insert into dry select 'the first stock copy changes no price either', count(*) = 0, count(*) || ' changed' from was_item w join clinic_reception.items rx on rx.id = w.id where rx.sale_price is distinct from w.sale_price;
insert into dry select 'the items that keep their price are exactly the listed ones', count(*) filter (where e.id is null or k.item_id is null or k.price <> e.price_today or k.store_price <> e.price_after) = 0, count(k.item_id) || ' kept'
  from expected e full join (select k.* from clinic_reception.store_price_keep k join public.inventory_items i on i.id = k.item_id and i.active) k on k.item_id = e.id;
-- and when somebody decides for all of them
do $$ begin perform clinic_reception.store_price_take(); perform clinic_reception.sync_stock((select ws from ctx)); end $$;
insert into dry select 'after the decision no item keeps an older price', count(*) = 0, null from clinic_reception.store_price_keep;
insert into dry select 'every linked item: reception price = store price', count(*) filter (where not same) = 0, count(*) filter (where same) || ' of ' || count(*) from (
  select rx.sale_price = clinic_reception.round_item_price(i.current_sale_price, i.max_sale_price) or (i.current_sale_price <= 0 and rx.patient_billable) same
    from clinic_reception.items rx join ctx c on c.ws = rx.workspace_id join public.inventory_items i on i.id = rx.inventory_item_id) q;
insert into dry select 'every linked item: reception cost = store cost', count(*) filter (where rx.highest_cost <> clinic_finance.inventory_store_cost(rx.inventory_item_id)::numeric(14,4)) = 0, count(*) || ' items'
  from clinic_reception.items rx join ctx c on c.ws = rx.workspace_id where rx.inventory_item_id is not null;
insert into dry select 'stock without a lot: reception cost = store average', count(*) filter (where l.unit_cost <> clinic_finance.inventory_unlotted_cost(rx.inventory_item_id)::numeric(14,4)) = 0, count(*) || ' items'
  from clinic_reception.lots l join ctx c on c.ws = l.workspace_id join clinic_reception.items rx on rx.id = l.item_id where l.inventory_unlotted;
insert into dry select 'the prices that changed are exactly the listed ones', count(*) filter (where e.id is null or ch.id is null or ch.sale_price <> e.price_after or ch.old <> e.price_today) = 0,
    'listed ' || count(e.id) || ' · changed ' || count(ch.id) || ' (dearer ' || count(*) filter (where ch.sale_price > ch.old) || ', cheaper ' || count(*) filter (where ch.sale_price < ch.old) || ') · unchanged ' || (select count(*) from was_item) - count(ch.id)
  from expected e full join (select rx.inventory_item_id id, rx.sale_price, w.sale_price old from was_item w join clinic_reception.items rx on rx.id = w.id join public.inventory_items i on i.id = rx.inventory_item_id
    where i.active and rx.sale_price is distinct from w.sale_price) ch on ch.id = e.id;
insert into dry select 'changed prices, kind ' || k.kind, true, count(e.id) || ' items' from (values ('1 not charged today, starts to be charged', '1'), ('2 charged today, stops being charged', '2'), ('3 no lot, an older price was kept', '3'),
    ('4 a lot dearer than every purchase order', '4'), ('5 price typed or set in the store', '5')) k(kind, c) left join expected e on left(e.kind, 1) = k.c group by k.kind;
insert into dry select 'nothing already written changed: orders, visits, invoices, sales, movements, entries, store prices', count(*) filter (where (w.n, w.h) is distinct from (f.n, f.h)) = 0,
    sum(w.n) || ' rows in ' || count(*) || ' tables' || coalesce(' · DIFFERENT: ' || string_agg(w.t, ', ') filter (where (w.n, w.h) is distinct from (f.n, f.h)), '') from was_rows w join pg_temp.fingerprint() f on f.t = w.t;
-- a second copy with nothing changed writes no row
create temp table held as select 'item' k, id, ctid::text c from clinic_reception.items union all select 'lot', id, ctid::text from clinic_reception.lots;
do $$ begin perform clinic_reception.sync_stock((select ws from ctx)); end $$;
insert into dry select 'nothing changed: no item and no lot is written', count(*) = 0, count(*) || ' of ' || (select count(*) from held) || ' rows written'
  from held h join (select 'item' k, id, ctid::text c from clinic_reception.items union all select 'lot', id, ctid::text from clinic_reception.lots) n on n.k = h.k and n.id = h.id where n.c <> h.c;
-- two invented items: without a lot (100 then 200), and with lots (100 then 200)
do $$ declare c record; loc uuid; a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); ra uuid := gen_random_uuid(); rb uuid := gen_random_uuid(); la uuid := gen_random_uuid(); lb uuid := gen_random_uuid(); p1 numeric; p2 numeric; x numeric; m text; begin
  select * into c from ctx;
  select l.inventory_location_id into loc from clinic_reception.locations l where l.workspace_id = c.ws and l.inventory_location_id is not null order by l.id limit 1;
  insert into public.inventory_items(id, sku, name, base_unit, markup_percent, current_sale_price, use_standard_markup, patient_billable, created_by)
    values (a, 'DRY-ONE-SOURCE-A', 'dry run item a', 'pc', 25, 125, false, true, c.me), (b, 'DRY-ONE-SOURCE-B', 'dry run item b', 'pc', 25, 0, false, true, c.me);
  insert into clinic_reception.items(id, workspace_id, code, name, unit, markup, inventory_item_id) values (ra, c.ws, 'DRY-ONE-SOURCE-A', 'dry run item a', 'pc', 25, a), (rb, c.ws, 'DRY-ONE-SOURCE-B', 'dry run item b', 'pc', 25, b);
  insert into dry select 'a billable item with no price is refused, not given at zero', clinic_reception.supply_price_missing(null, rb), null;
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, created_by) values (a, loc, 'receipt', 10, 100, c.me);
  insert into public.inventory_lots(id, item_id, lot_number, received_quantity, unit_cost, created_by) values (la, b, 'DRY-1', 10, 100, c.me);
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, created_by) values (b, loc, la, 'opening_balance', 10, 100, c.me);
  perform clinic_reception.sync_stock(c.ws);
  select sale_price into p1 from clinic_reception.items where id = ra; select sale_price into p2 from clinic_reception.items where id = rb;
  insert into dry values ('invented items bought at 100: both sell at 125', p1 = 125 and p2 = 125, p1 || ' / ' || p2);
  -- the second purchase: the store sets the price of the first item (as its receipt screen does), the dearer lot sets the second
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, created_by) values (a, loc, 'receipt', 10, 200, c.me);
  update public.inventory_items set current_sale_price = 250 where id = a;
  insert into public.inventory_lots(id, item_id, lot_number, received_quantity, unit_cost, created_by) values (lb, b, 'DRY-2', 10, 200, c.me);
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, created_by) values (b, loc, lb, 'receipt', 10, 200, c.me);
  select sale_price into p1 from clinic_reception.items where id = ra; select sale_price into p2 from clinic_reception.items where id = rb;
  insert into dry values ('bought again at 200: the price set in the store is there at once, the supply that waits for approval keeps 125', p1 = 250 and p2 = 125 and (select count(*) = 1 from clinic_finance.supply_price_reviews q where q.item_id = b and q.status = 'pending' and q.unit_cost = 200 and q.quantity = 10), p1 || ' / ' || p2);
  perform set_config('inventory.fixed_price_change', '1', true); update public.inventory_items set fixed_sale_price = 250, current_sale_price = 250 where id = b; perform set_config('inventory.fixed_price_change', '', true);
  select sale_price into p2 from clinic_reception.items where id = rb; insert into dry values ('approved at 250: it reaches the reception at once', p2 = 250, p2::text);
  perform clinic_reception.sync_stock(c.ws);
  select l.unit_cost into x from clinic_reception.lots l where l.item_id = ra and l.inventory_unlotted;
  insert into dry values ('without a lot: cost 150, the average of the two purchases', x = 150, x::text);
exception when others then get stacked diagnostics m = message_text; insert into dry values ('the invented items could be tried', false, sqlstate || ' ' || m); end $$;
-- >>> BEGIN rollback body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_reception.store_price_saved_defs') is null then raise exception 'الملف ده مش متطبّق'; end if;
  for r in select * from clinic_reception.store_price_saved_defs where name <> 'trigger' order by name loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.name::regprocedure) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد الملف ده — ارجع في الأحدث الأول', r.name; end if;
    execute r.def;
  end loop;
  execute (select def from clinic_reception.store_price_saved_defs where name = 'trigger');
end $$;
drop trigger reception_store_price_follow on public.inventory_items;
drop trigger inventory_unpurchased_markup on public.inventory_items;
drop trigger inventory_price_new_lot on public.inventory_movements;
drop function clinic_reception.store_price_follow();
drop function clinic_finance.inventory_unpurchased_markup();
drop function clinic_finance.inventory_price_new_lot();
drop function clinic_reception.items_from_store(uuid, uuid);
drop function clinic_finance.inventory_unlotted_cost(uuid);
drop function clinic_finance.inventory_store_cost(uuid);
drop function clinic_reception.store_price_take(text[]);
drop table clinic_reception.store_price_keep;
drop table clinic_reception.store_price_saved_defs;
-- >>> END rollback body <<<
insert into dry select 'after the rollback the two functions have the same bodies', bool_and(w.d = md5(pg_get_functiondef(w.f::regprocedure))), null from was_fn w;
insert into dry select 'after the rollback the two functions have the same grants', bool_and(w.a = pg_temp.acl(w.f)), null from was_fn w;
insert into dry select 'after the rollback the triggers are the same', w.d = (select string_agg(pg_get_triggerdef(t.oid), E'\n' order by t.tgrelid::regclass::text, t.tgname) from pg_trigger t
  where not t.tgisinternal and t.tgrelid in ('clinic_reception.items'::regclass, 'public.inventory_items'::regclass, 'public.inventory_movements'::regclass)), null from was_tr w;
insert into dry select 'after the rollback the new functions and table are gone', bool_and(to_regprocedure(f) is null) and to_regclass('clinic_reception.store_price_saved_defs') is null and to_regclass('clinic_reception.store_price_keep') is null, null
  from unnest(array['clinic_reception.items_from_store(uuid,uuid)','clinic_reception.store_price_follow()','clinic_finance.inventory_store_cost(uuid)','clinic_finance.inventory_unlotted_cost(uuid)','clinic_finance.inventory_price_new_lot()','clinic_finance.inventory_unpurchased_markup()','clinic_reception.store_price_take(text[])']) f;
select case when ok then 'PASS' else 'FAIL' end result, step, actual from dry order by ok nulls first, step;
rollback;
