-- READ-ONLY probe (begin … rollback, nothing written): why ITM-0000242 (Fortamind) and ITM-0000243 (gast-reg) sell at 0% margin.
-- Prints, per item: pricing kind, markup / standard-markup flag, fixed price, current sale price, highest purchase cost, temp-item flag,
-- the standard-markup setting, every purchase-type receipt (reference type, unit cost, when), the reception mirror price, the
-- outside-pharmacy purchases on it, and the last price-history rows. No patient or staff names; ids cut to 8 characters.
begin;
set transaction read only;
set local statement_timeout = '30s';
with it as (select i.*, to_jsonb(i) j from public.inventory_items i where i.sku in ('ITM-0000242', 'ITM-0000243'))
select '01 item' part, it.sku, it.name,
  jsonb_build_object('pricing_kind', it.j->>'pricing_kind', 'markup_percent', it.markup_percent, 'use_standard_markup', it.j->>'use_standard_markup',
    'fixed_sale_price', it.j->>'fixed_sale_price', 'current_sale_price', it.current_sale_price,
    'highest_purchase', clinic_finance.inventory_highest_purchase(it.id), 'pending_review', it.j->>'pending_review',
    'patient_billable', it.j->>'patient_billable', 'base_unit', it.base_unit, 'created_at', it.created_at::date) detail
  from it
union all
select '02 standard markup setting', null, null, to_jsonb(s) - 'updated_by' from clinic_finance.inventory_pricing_settings s
union all
select '03 receipts', i.sku, null,
  jsonb_build_object('reference_type', m.reference_type, 'movement_type', m.movement_type, 'qty', m.quantity_delta, 'unit_cost', m.unit_cost,
    'at', to_char(m.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'))
  from public.inventory_items i join public.inventory_movements m on m.item_id = i.id
 where i.sku in ('ITM-0000242', 'ITM-0000243') and m.quantity_delta > 0
union all
select '04 reception mirror', i.sku, null, jsonb_build_object('rx_item', left(r.id::text, 8), 'sale_price', to_jsonb(r)->>'sale_price', 'markup', to_jsonb(r)->>'markup')
  from public.inventory_items i join clinic_reception.items r on r.inventory_item_id = i.id
 where i.sku in ('ITM-0000242', 'ITM-0000243')
union all
select '05 pharmacy purchases', i.sku, null,
  jsonb_build_object('id', left(pp.id::text, 8), 'unit_cost', pp.unit_cost, 'total', pp.total, 'sale_price', pp.sale_price, 'new_item', pp.new_item,
    'paid_from', to_jsonb(pp)->>'paid_from', 'status', to_jsonb(pp)->>'status', 'at', to_char(pp.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'))
  from public.inventory_items i join clinic_reception.pharmacy_purchases pp on pp.inventory_item_id = i.id
 where i.sku in ('ITM-0000242', 'ITM-0000243')
union all
select '06 price history', i.sku, null,
  jsonb_build_object('prev', h.previous_price, 'new', h.new_price, 'prev_markup', h.previous_markup, 'new_markup', h.new_markup,
    'at', to_char(h.changed_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'))
  from public.inventory_items i join public.inventory_price_history h on h.item_id = i.id
 where i.sku in ('ITM-0000242', 'ITM-0000243')
union all
select '07 medicine items at 0% (count)', null, null,
  jsonb_build_object('medicine', count(*) filter (where to_jsonb(i)->>'pricing_kind' = 'medicine'),
    'medicine_sold_at_cost', count(*) filter (where to_jsonb(i)->>'pricing_kind' = 'medicine' and i.current_sale_price <= coalesce(clinic_finance.inventory_highest_purchase(i.id), 0)),
    'temp_items_pending', count(*) filter (where (to_jsonb(i)->>'pending_review')::boolean))
  from public.inventory_items i where i.active
order by 1, 2;
rollback;
