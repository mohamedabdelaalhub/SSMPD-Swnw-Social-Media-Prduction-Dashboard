-- READ ONLY, before applying 20261227150000_stock_price_one_source: which item prices in the reception would change, and how. Item codes and figures only, no names.
-- price_today = what the next «تنفيذ» / «بيع مستلزمات» charges now (the old formula with its fixed-price, zero-price and rounding rules).
-- price_after = the price in the store, which it charges after the file. Two answers: totals per kind, then one row per item. The figures stay inside the clinic.
begin transaction read only;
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
select 'TOTAL' code, k.kind, count(*) items, count(*) filter (where k.price_after > k.price_today) dearer, count(*) filter (where k.price_after < k.price_today) cheaper,
       null::numeric price_today, null::numeric price_after, null::numeric on_hand, null::boolean flagged_billable from kinds k group by k.kind
union all
select k.code, k.kind, null, null, null, k.price_today, k.price_after, k.on_hand, k.flagged from kinds k
order by items nulls last, kind, code;
rollback;
