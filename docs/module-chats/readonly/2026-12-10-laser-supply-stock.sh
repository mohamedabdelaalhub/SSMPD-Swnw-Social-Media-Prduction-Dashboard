# READ-ONLY
# Reception chat 2 — laser execute refused «المخزون المتاح غير كاف أو منتهي الصلاحية» for the consumable «سكين بروتيكتور» (ITM-0000595).
# The message comes from clinic_reception.consume(), which only sees stock in clinic_reception.lots/movements at the chosen location.
# clinic_reception.sync_stock() copies public inventory stock into those tables ONLY through public.inventory_lots (movements joined by
# lot_id) — so stock received WITHOUT a lot (track_lots=false, lot_id NULL) never reaches the reception side. This checks that, plus the
# location mapping and how many other items are in the same situation. Ids (8 chars) / counts / quantities only. ROLLBACK.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '120s';
-- 01 the item in public inventory: lots, movements with / without lot per location
select '01 inv item' q, left(i.id::text, 8) item, i.track_lots, i.base_unit, (select count(*) from public.inventory_lots l where l.item_id = i.id) lots
  from public.inventory_items i where i.id::text like '265a1460%';
select '02 inv stock' q, left(m.location_id::text, 8) loc, (m.lot_id is null) no_lot, sum(m.quantity_delta) qty, count(*) moves
  from public.inventory_movements m where m.item_id::text like '265a1460%' group by 2, 3 order by 2, 3;
-- 03 reception side of the same item (live Sono workspace)
select '03 rx item' q, left(rx.id::text, 8) rx_item, rx.track_expiry, (select count(*) from clinic_reception.lots l where l.item_id = rx.id) rx_lots,
       (select coalesce(sum(m.quantity), 0) from clinic_reception.movements m where m.item_id = rx.id) rx_qty
  from clinic_reception.items rx where rx.inventory_item_id::text like '265a1460%' and rx.workspace_id = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3';
-- 04 reception locations of the workspace ↔ inventory locations, and their consume sections
select '04 rx loc' q, left(l.id::text, 8) rx_loc, left(coalesce(l.inventory_location_id::text, '-'), 8) inv_loc,
       (select string_agg(c.section, ',') from clinic_reception.consume_locations c where c.location_id = l.id) sections
  from clinic_reception.locations l where l.workspace_id = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3' order by 2;
-- 05 impact: reception-linked items whose public stock at MAPPED locations is (partly) without a lot → invisible to reception
select '05 impact' q, count(distinct rx.id) items_with_unlotted_stock, coalesce(sum(s.qty), 0) unlotted_qty
  from clinic_reception.items rx
  join (select m.item_id, m.location_id, sum(m.quantity_delta) qty from public.inventory_movements m where m.lot_id is null group by 1, 2 having sum(m.quantity_delta) > 0) s
    on s.item_id = rx.inventory_item_id
  join clinic_reception.locations l on l.inventory_location_id = s.location_id and l.workspace_id = rx.workspace_id
 where rx.workspace_id = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3';
select '06 inv items track_lots' q, track_lots, count(*) from public.inventory_items where active group by 2;
-- 07 the order: service snapshot bom size + what the laser department maps to
select '07 order' q, left(o.id::text, 8) ord, o.status, o.snapshot->>'code' code, o.snapshot->>'department' dept, jsonb_array_length(coalesce(o.snapshot->'bom', '[]')) bom
  from clinic_reception.orders o where o.id::text like '90f8eb29%';
-- 08 signature of the inventory balance helper the mirror uses (lot NULL handling)
select '08 fn' q, p.oid::regprocedure::text from pg_proc p where p.proname = 'inventory_location_balance';
rollback;
SQL
