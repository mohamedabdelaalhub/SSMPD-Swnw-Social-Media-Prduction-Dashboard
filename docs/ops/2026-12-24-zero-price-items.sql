-- READ ONLY, for the accounts: the stock items a patient pays for whose calculated price comes out 0. Codes and figures only, no names.
-- Today the system keeps charging kept_price. The accounts decide for each code: set a fixed price, or enter its purchase cost (and its markup).
begin transaction read only;
select i.code reception_code, coalesce(to_jsonb(v)->>'sku', '') store_code, i.unit, i.sale_price kept_price, i.highest_cost, i.markup markup_percent,
       coalesce(v.pricing_kind, '') pricing_kind, v.fixed_sale_price,
       (select count(*) from public.inventory_lots l where l.item_id = v.id) lots, (select max(l.unit_cost) from public.inventory_lots l where l.item_id = v.id) highest_lot_cost,
       (select coalesce(sum(m.quantity_delta), 0) from public.inventory_movements m where m.item_id = v.id) in_stock, v.active
  from clinic_reception.items i join clinic_reception.workspaces w on w.id = i.workspace_id and w.mode = 'live' join public.inventory_items v on v.id = i.inventory_item_id
 where i.patient_billable
   and (case when v.pricing_kind = 'fixed' and v.fixed_sale_price is not null then v.fixed_sale_price
             else round(greatest(i.highest_cost, coalesce((select max(l.unit_cost) from public.inventory_lots l where l.item_id = v.id), 0)) * (1 + i.markup / 100), 2) end) <= 0
 order by i.code;
rollback;
