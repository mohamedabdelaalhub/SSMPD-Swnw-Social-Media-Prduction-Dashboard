-- 20261219360000_pharmacy_discount_invoice — «فاتورة صيدلية بسعر البيع» (owner 2026-12-19 «موافق نبني خصم الصيدلية», mockup
-- docs/ui-references/mockups/20261219-pharmacy-discount/pharmacy-discount-{desktop,mobile}.png @fee8e1164).
-- In «فاتورة مورد مباشرة» (public.inventory_direct_invoice, 20261122270000) a switch makes each line carry the pharmacy's SALE price per
-- package + the discount % written on the paper:
--   * cost per package = round(sale × (1 − % / 100), 2), computed HERE (the client's figure is ignored) and passed to the EXISTING save as
--     package_cost → stock, supplier account and posting are exactly those of an ordinary invoice of that cost (nothing new posts);
--   * the sale price and % are kept per line in clinic_finance.pharmacy_invoice_lines (new table, read by nobody but finance tools);
--   * after the save, each item becomes «سعر ثابت» = the pharmacy price per piece (round(sale / units_per_pack, 2)), with a price-history
--     row + audit (same as «سعر بيع ثابت», 20261127280000), and gets public.inventory_items.max_sale_price = that price;
--   * guard: an item with max_sale_price can never be sold above it — the BEFORE trigger zzz_inventory_max_sale_price (fires after
--     zz_inventory_fixed_price, which sets the final price) refuses «لا يُباع الصنف بأعلى من سعر الصيدلية». A later pharmacy invoice
--     moves the price and the ceiling together. Items without max_sale_price (every existing item) behave exactly as today: no backfill.
-- Month-end: the pharmacy is an ordinary supplier → the existing «كشف حساب المورد» lists these invoices and «سداد مورد» pays them.
-- Rename-wrapper (old body → clinic_finance.inventory_direct_invoice_before_pharmacy, still called for everything).
-- Rollback: supabase/rollbacks/20261219360000_pharmacy_discount_invoice.rollback.sql. Live dry-run: tests/pharmacy-discount-live-rollback.sql
begin;
-- >>> body (copied verbatim into tests/pharmacy-discount-live-rollback.sql) >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.inventory_direct_invoice(text,jsonb)') is null then raise exception 'طبّق «فاتورة مورد مباشرة» (20261122270000) الأول'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'inventory_items' and column_name = 'fixed_sale_price') then
    raise exception 'طبّق «سعر بيع ثابت» (20261127280000) الأول'; end if;
end $$;

-- the ceiling (null = no ceiling: every existing item unchanged)
alter table public.inventory_items add column max_sale_price numeric(14,2) check (max_sale_price is null or max_sale_price >= 0);
create function public.inventory_max_sale_price_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.max_sale_price is not null and new.current_sale_price > new.max_sale_price then
    raise exception 'لا يُباع الصنف بأعلى من سعر الصيدلية (% ج.م للقطعة) — «%»', new.max_sale_price, new.name
      using errcode = '23514', hint = 'max_sale_price';
  end if;
  return new;
end $$;
revoke all on function public.inventory_max_sale_price_guard() from public, anon, authenticated;
create trigger zzz_inventory_max_sale_price before insert or update on public.inventory_items
  for each row execute function public.inventory_max_sale_price_guard();

-- the paper's figures per line
create table clinic_finance.pharmacy_invoice_lines(
  id uuid primary key default gen_random_uuid(),
  receipt_id uuid not null,
  item_id uuid not null references public.inventory_items(id),
  packs numeric(14,3) not null check (packs > 0),
  sale_package_price numeric(14,2) not null check (sale_package_price > 0),
  discount_percent numeric(6,3) not null check (discount_percent >= 0 and discount_percent < 100),
  package_cost numeric(14,2) not null check (package_cost >= 0),
  unit_sale_price numeric(14,2) not null check (unit_sale_price >= 0),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  unique (receipt_id, item_id));
alter table clinic_finance.pharmacy_invoice_lines enable row level security;
revoke all on clinic_finance.pharmacy_invoice_lines from public, anon, authenticated;

-- the save: rename-wrapper
alter function public.inventory_direct_invoice(text, jsonb) set schema clinic_finance;
alter function clinic_finance.inventory_direct_invoice(text, jsonb) rename to inventory_direct_invoice_before_pharmacy;
revoke all on function clinic_finance.inventory_direct_invoice_before_pharmacy(text, jsonb) from public, anon, authenticated;

create function public.inventory_direct_invoice(p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- pharmacy_discount wrapper
declare me uuid := public.my_admin_id(); r jsonb; res jsonb; it public.inventory_items%rowtype; lines jsonb := '[]'; fig jsonb := '[]';
  sp numeric; pct numeric; pc numeric; up numeric; packs numeric; x jsonb;
begin
  if p_action <> 'save' or coalesce(p_payload->>'pharmacy', '') <> 'true' or jsonb_typeof(p_payload->'lines') is distinct from 'array' then
    return clinic_finance.inventory_direct_invoice_before_pharmacy(p_action, p_payload);
  end if;
  for r in select * from jsonb_array_elements(p_payload->'lines') loop
    select * into it from public.inventory_items where id = case when r->>'item_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (r->>'item_id')::uuid end and active;
    if not found then raise exception 'صنف غير موجود في الفاتورة'; end if;
    begin sp := (r->>'sale_package_price')::numeric; pct := coalesce(nullif(r->>'discount_percent', '')::numeric, 0);
    exception when others then raise exception 'راجع سعر البيع والخصم لـ«%»', it.name; end;
    if sp is null or sp <= 0 or sp > 1000000 or sp <> round(sp, 2) or sp::text in ('NaN', 'Infinity', '-Infinity') then
      raise exception 'اكتب سعر البيع للعبوة لـ«%»', it.name; end if;
    if pct < 0 or pct >= 100 or pct <> round(pct, 3) or pct::text in ('NaN', 'Infinity', '-Infinity') then
      raise exception 'نسبة الخصم لـ«%» لازم تكون من 0 لأقل من 100', it.name; end if;
    pc := round(sp * (1 - pct / 100), 2);
    up := round(sp / it.units_per_pack, 2);
    packs := round(nullif(r->>'quantity', '')::numeric / it.units_per_pack, 3);
    lines := lines || jsonb_build_array((r - 'sale_package_price' - 'discount_percent') || jsonb_build_object('package_cost', pc));
    fig := fig || jsonb_build_array(jsonb_build_object('item_id', it.id, 'packs', packs, 'sp', sp, 'pct', pct, 'pc', pc, 'up', up));
  end loop;
  res := clinic_finance.inventory_direct_invoice_before_pharmacy('save', (p_payload - 'pharmacy') || jsonb_build_object('lines', lines));
  if coalesce((res->>'repeat')::boolean, false) then return res || jsonb_build_object('pharmacy', true); end if;
  for x in select * from jsonb_array_elements(fig) loop
    insert into clinic_finance.pharmacy_invoice_lines(receipt_id, item_id, packs, sale_package_price, discount_percent, package_cost, unit_sale_price, created_by)
      values ((res->>'id')::uuid, (x->>'item_id')::uuid, (x->>'packs')::numeric, (x->>'sp')::numeric, (x->>'pct')::numeric, (x->>'pc')::numeric, (x->>'up')::numeric, me);
    select * into it from public.inventory_items where id = (x->>'item_id')::uuid for update;
    perform set_config('inventory.fixed_price_change', '1', true);
    if it.current_sale_price is distinct from (x->>'up')::numeric or it.pricing_kind <> 'fixed' then
      insert into public.inventory_price_history(item_id, previous_price, new_price, previous_markup, new_markup, changed_by)
        values (it.id, it.current_sale_price, (x->>'up')::numeric, it.markup_percent, it.markup_percent, me);
    end if;
    update public.inventory_items set pricing_kind = 'fixed', fixed_sale_price = (x->>'up')::numeric, max_sale_price = (x->>'up')::numeric, updated_at = now()
     where id = it.id;
    perform set_config('inventory.fixed_price_change', '', true);
    insert into public.inventory_audit_events(entity_id, kind, actor_id, detail)
      values (it.id, 'pharmacy_price', me, 'سعر الصيدلية ' || (x->>'up') || ' للقطعة (سعر البيع ' || (x->>'sp') || ' للعبوة، خصم ' || (x->>'pct') || '%) — فاتورة ' || coalesce(res->>'reference', ''));
  end loop;
  return res || jsonb_build_object('pharmacy', true,
    'sale_total', (select round(sum((fx->>'sp')::numeric * (fx->>'packs')::numeric), 2) from jsonb_array_elements(fig) fx),
    'items', fig);
end $$;
revoke all on function public.inventory_direct_invoice(text, jsonb) from public, anon;
grant execute on function public.inventory_direct_invoice(text, jsonb) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
