-- Fixed sale prices reach the patient bill in reception (bug found 2026-12-02 while building the pharmacy purchase; owner set
-- «بي كومب امبول» 25 / «كيتولاك امبول» 20 / «ستيمولان امبول» 10 as fixed). راجعت قرارات المالك.
-- Billable supplies at «تنفيذ» / «مستلزمات الزيارة» are priced from clinic_reception.items.sale_price. clinic_reception.sync_stock
-- (20261017044739) recomputes it as highest cost × (1 + markup) on every execute — it never knew pricing_kind = 'fixed'
-- (20261127280000), so a fixed item billed at the computed price while the inventory screens showed the fixed one.
--   * BEFORE INSERT / UPDATE trigger zz_reception_fixed_price on clinic_reception.items: a row linked to a fixed inventory item
--     always keeps sale_price = fixed_sale_price (whatever path writes it: sync_stock, catalog sync, manual).
--   * AFTER UPDATE trigger on public.inventory_items when the fixed price or the pricing kind changes: the reception rows follow.
--     (mirror_item_price writes only current_sale_price / markup back, so there is no loop.)
--   * One-time: the reception rows of today's fixed items take their fixed price.
-- Nothing else changes; non-fixed items keep the computed price exactly as before.
-- Rollback: supabase/rollbacks/20261202120000_reception_fixed_price.rollback.sql
begin;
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

commit;
