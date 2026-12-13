# READ-ONLY
# Reception chat 2 — meeting 2026-12-13 item 11: «4 مخازن وواحد بس شغال للمستهلكات → نقص وهمي».
# For the live Sono reception workspace: which inventory locations exist (active?), how reception locations map to them, which location(s)
# clinic_reception.consume() reads per section (consume_locations), and the consumables that look SHORT at the consume location while stock
# sits elsewhere (public inventory per location, and reception lots/movements per location). Ids (8 chars) / names of places and items /
# quantities only — no patient data. One transaction, ROLLBACK.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '120s';
create temp table ws on commit drop as
  select id from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
-- 01 inventory locations (all) with how many items have positive stock there
select '01 inv loc' q, left(l.id::text, 8) loc, l.name, l.kind, l.active,
       (select count(*) from (select m.item_id from public.inventory_movements m where m.location_id = l.id group by 1 having sum(m.quantity_delta) > 0) x) items_in_stock
  from public.inventory_locations l order by l.kind, l.name;
-- 02 reception locations of the workspace ↔ inventory location, and the sections consume() reads them for
select '02 rx loc' q, left(rl.id::text, 8) rx_loc, rl.name, left(coalesce(rl.inventory_location_id::text, '-'), 8) inv_loc,
       coalesce((select string_agg(c.section, ',' order by c.section) from clinic_reception.consume_locations c where c.location_id = rl.id), '— (not a consume location)') consume_sections,
       (select count(*) from (select m.item_id from clinic_reception.movements m where m.location_id = rl.id group by 1 having sum(m.quantity) > 0) x) rx_items_in_stock
  from clinic_reception.locations rl where rl.workspace_id = (select id from ws) order by rl.name;
-- 03 sections with NO consume location at all (consume() then has nowhere to read)
select '03 section w/o consume loc' q, s.section
  from (values ('general'), ('physio'), ('dental')) s(section)
 where not exists (select 1 from clinic_reception.consume_locations c where c.workspace_id = (select id from ws) and c.section = s.section);
-- 04 consumables «ناقص» at every consume location of a section, but with stock at another location (public or reception) → fake shortage
with rx_stock as (
  select m.item_id, m.location_id, sum(m.quantity) qty from clinic_reception.movements m where m.workspace_id = (select id from ws) group by 1, 2),
cons as (select c.section, c.location_id from clinic_reception.consume_locations c where c.workspace_id = (select id from ws)),
inv_stock as (
  select m.item_id, m.location_id, sum(m.quantity_delta) qty from public.inventory_movements m group by 1, 2 having sum(m.quantity_delta) > 0),
per as (
  select i.id rx_item, i.code, i.name, i.inventory_item_id, c.section,
         coalesce((select sum(r.qty) from rx_stock r join cons c2 on c2.location_id = r.location_id and c2.section = c.section where r.item_id = i.id), 0) at_consume,
         coalesce((select sum(r.qty) from rx_stock r where r.item_id = i.id and r.location_id not in (select location_id from cons c3 where c3.section = c.section)), 0) rx_elsewhere,
         coalesce((select sum(v.qty) from inv_stock v where v.item_id = i.inventory_item_id), 0) inv_total
    from clinic_reception.items i cross join (select distinct section from cons) c
   where i.workspace_id = (select id from ws))
select '04 fake short' q, section, code, name, at_consume, rx_elsewhere, inv_total
  from per where at_consume <= 0 and (rx_elsewhere > 0 or inv_total > 0)
 order by section, name limit 200;
-- 06 where the public stock of those items sits (top 60 item × location)
select '06 inv where' q, left(m.location_id::text, 8) inv_loc, (select name from public.inventory_locations where id = m.location_id) loc_name,
       count(distinct m.item_id) items, round(sum(m.quantity_delta), 3) qty
  from public.inventory_movements m
  join clinic_reception.items i on i.inventory_item_id = m.item_id and i.workspace_id = (select id from ws)
 group by 2, 3 having sum(m.quantity_delta) > 0 order by items desc limit 60;
rollback;
SQL
