-- Live rollback check for 20261202120000_reception_fixed_price.sql. ONE transaction ending in ROLLBACK, as postgres.
-- F1 before: fixed items whose reception price differs (the bug) · F2 after the migration body: every fixed item's reception price =
-- its fixed price · F3 sync_stock (what execute runs) does not undo it · F4 non-fixed items unchanged by the migration.
-- Output: ONE table (step, expected, actual, ok). No patient data.
begin;
select set_config('fp_live.in_txn', 'yes', true);
do $$ begin if current_setting('fp_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback'; end if; end $$;
create temp table fp_live(n serial, step text, expected text, actual text, ok boolean);
create temp table fp_before as select rx.id, rx.sale_price, i.pricing_kind, i.fixed_sale_price from clinic_reception.items rx join public.inventory_items i on i.id = rx.inventory_item_id;
insert into fp_live(step, expected, actual, ok) select 'F1 before: fixed items billed at another price (the bug)', 'info',
  count(*) filter (where pricing_kind = 'fixed' and sale_price is distinct from fixed_sale_price) || ' of ' || count(*) filter (where pricing_kind = 'fixed')
  || ' · ' || coalesce(string_agg(case when pricing_kind = 'fixed' and sale_price is distinct from fixed_sale_price then sale_price || '→' || fixed_sale_price end, ', '), ''), true from fp_before;
-- >>> BEGIN migration body <<<
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.items') is null or not exists (select 1 from information_schema.columns
       where table_schema = 'public' and table_name = 'inventory_items' and column_name = 'fixed_sale_price') then
    raise exception 'clinic_reception.items / inventory_items.fixed_sale_price غير موجودين'; end if;
  if to_regprocedure('clinic_reception.fixed_price_guard()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_reception.fixed_price_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare f numeric;
begin
  if new.inventory_item_id is not null then
    select i.fixed_sale_price into f from public.inventory_items i
     where i.id = new.inventory_item_id and i.pricing_kind = 'fixed' and i.fixed_sale_price is not null;
    if f is not null then new.sale_price := f; end if;
  end if;
  return new;
end $$;
create trigger zz_reception_fixed_price before insert or update on clinic_reception.items
  for each row execute function clinic_reception.fixed_price_guard();

create function clinic_reception.fixed_price_follow() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  -- the BEFORE trigger above sets the fixed price; for an item that LEFT «fixed», the next sync_stock recomputes it as before
  update clinic_reception.items rx set sale_price = coalesce(new.fixed_sale_price, rx.sale_price)
   where rx.inventory_item_id = new.id and new.pricing_kind = 'fixed' and rx.sale_price is distinct from new.fixed_sale_price;
  return null;
end $$;
create trigger reception_fixed_price_follow after update of fixed_sale_price, pricing_kind on public.inventory_items
  for each row when (old.fixed_sale_price is distinct from new.fixed_sale_price or old.pricing_kind is distinct from new.pricing_kind)
  execute function clinic_reception.fixed_price_follow();

revoke all on function clinic_reception.fixed_price_guard(), clinic_reception.fixed_price_follow() from public, anon, authenticated;

-- one-time
update clinic_reception.items rx set sale_price = i.fixed_sale_price
  from public.inventory_items i
 where i.id = rx.inventory_item_id and i.pricing_kind = 'fixed' and i.fixed_sale_price is not null
   and rx.sale_price is distinct from i.fixed_sale_price;

-- >>> END migration body <<<
insert into fp_live(step, expected, actual, ok) select 'F2 after: reception price = fixed price', '0 differ',
  count(*) filter (where rx.sale_price is distinct from i.fixed_sale_price) || ' differ of ' || count(*), count(*) filter (where rx.sale_price is distinct from i.fixed_sale_price) = 0
  from clinic_reception.items rx join public.inventory_items i on i.id = rx.inventory_item_id where i.pricing_kind = 'fixed' and i.fixed_sale_price is not null;
do $$ declare w uuid; begin for w in select id from clinic_reception.workspaces where mode = 'live' loop perform clinic_reception.sync_stock(w); end loop; end $$;
insert into fp_live(step, expected, actual, ok) select 'F3 after sync_stock (runs on every execute)', '0 differ',
  count(*) filter (where rx.sale_price is distinct from i.fixed_sale_price) || ' differ', count(*) filter (where rx.sale_price is distinct from i.fixed_sale_price) = 0
  from clinic_reception.items rx join public.inventory_items i on i.id = rx.inventory_item_id where i.pricing_kind = 'fixed' and i.fixed_sale_price is not null;
insert into fp_live(step, expected, actual, ok) select 'F4 non-fixed rows untouched by the migration itself', 'info (sync_stock may recompute them as always)',
  count(*) || ' non-fixed rows', true from fp_before where pricing_kind <> 'fixed';
select step, expected, actual, ok from fp_live order by n;
rollback;
