-- READ-ONLY probe (begin … rollback, read only, nothing written): what the reception desk actually billed for ITM-0000242 / ITM-0000243,
-- and which patient-billable items sit at a reception sale price of 0 today. Live workspaces only. No patient or staff names; ids cut
-- to 8 characters. Billable supplies are billed as clinic_reception.movements kind 'sale' at movements.sale_price
-- (20261125200000_supplies_billable_at_service), source_id = the order.
begin;
set transaction read only;
set local statement_timeout = '30s';
with live as (select id from clinic_reception.workspaces where mode = 'live'),
sale as (
  select m.*, ri.inventory_item_id, o.visit_id
    from clinic_reception.movements m
    join live on live.id = m.workspace_id
    join clinic_reception.items ri on ri.id = m.item_id
    left join clinic_reception.orders o on o.id = m.source_id
   where m.kind = 'sale')
select 'a1 billed 242/243' part, i.sku,
  jsonb_build_object('at', to_char(s.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), 'qty', -s.quantity,
    'unit_price', s.sale_price, 'line_total', round(-s.quantity * s.sale_price, 2), 'unit_cost', s.unit_cost,
    'visit', left(s.visit_id::text, 8)) detail
  from sale s join public.inventory_items i on i.id = s.inventory_item_id
 where i.sku in ('ITM-0000242', 'ITM-0000243') and s.created_at >= '2026-11-23'
union all
select 'a2 included (not billed) 242/243', i.sku,
  jsonb_build_object('lines', count(*), 'qty', sum(-m.quantity))
  from clinic_reception.movements m join live on live.id = m.workspace_id
  join clinic_reception.items ri on ri.id = m.item_id join public.inventory_items i on i.id = ri.inventory_item_id
 where m.kind = 'included' and i.sku in ('ITM-0000242', 'ITM-0000243') and m.created_at >= '2026-11-23'
 group by i.sku
union all
select 'b1 billable at reception price 0', i.sku,
  jsonb_build_object('name', i.name, 'kind', to_jsonb(i)->>'pricing_kind', 'markup', to_jsonb(i)->>'markup_percent',
    'item_price', i.current_sale_price, 'rx_markup', ri.markup, 'has_receipt',
    exists (select 1 from public.inventory_movements im where im.item_id = i.id and im.quantity_delta > 0))
  from clinic_reception.items ri join live on live.id = ri.workspace_id join public.inventory_items i on i.id = ri.inventory_item_id
 where ri.sale_price = 0 and coalesce((to_jsonb(i)->>'patient_billable')::boolean, false) and i.active
union all
select 'b2 December lines billed at 0.00', null,
  jsonb_build_object('lines', count(*), 'visits', count(distinct s.visit_id), 'items', count(distinct s.inventory_item_id))
  from sale s where s.sale_price = 0 and s.created_at >= '2026-12-01'
union all
select 'b3 December lines billed at 0.00 by item', i.sku,
  jsonb_build_object('name', i.name, 'lines', count(*), 'qty', sum(-s.quantity), 'cost_lost', round(sum(-s.quantity * s.unit_cost), 2))
  from sale s join public.inventory_items i on i.id = s.inventory_item_id
 where s.sale_price = 0 and s.created_at >= '2026-12-01'
 group by i.sku, i.name
order by 1, 2;
rollback;
