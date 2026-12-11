-- Live dry-run of 20261211400000_reception_store_stock — ONE transaction ending in ROLLBACK (read-only function; nothing is written
-- except clinic_reception.sync_stock's own catch-up rows, rolled back too).
-- After the body, acting as the owner (owner_override; role stays postgres):
--   01 «سكين بروتيكتور» (inventory item 265a1460) at «فرعي مستلزمات تمريض» (44fca436) = its real balance (no-lot + unexpired lots);
--   02 for every reception item with stock: the answer = what clinic_reception.consume could issue right after sync_stock (unexpired
--      reception lots), store by store — i.e. the screen says «موجود» exactly when «تنفيذ» would find it;
--   03 no cost / lot column in the answer; 04 an empty list → [].
-- Output: one table + «999 all checks». Ids (8 chars) / quantities only.
begin;
set local statement_timeout = '180s';
create temp table ss_res(n serial, chk text, ok boolean, detail text) on commit drop;

-- >>> body >>>
set local lock_timeout = '5s';

create function public.clinic_reception_store_stock(p_workspace uuid, p_items uuid[])
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view'); live boolean;
begin
  if p_items is null or cardinality(p_items) = 0 then return '[]'::jsonb; end if;
  if cardinality(p_items) > 100 then raise exception 'طلب غير صالح'; end if;
  select coalesce(w.mode = 'live', false) into live from clinic_reception.workspaces w where w.id = p_workspace;
  live := coalesce(live, false);
  return coalesce((
    select jsonb_agg(jsonb_build_object('item_id', s.item_id, 'location_id', s.location_id, 'quantity', s.qty) order by s.item_id, s.location_id)
      from (select b.item_id, b.location_id, sum(b.qty) qty from (
              -- live + linked: the real inventory, per lot (a negative lot never hides another lot's stock)
              select rx.id item_id, loc.id location_id, greatest(sum(m.quantity_delta), 0) qty
                from clinic_reception.items rx
                join clinic_reception.locations loc on loc.workspace_id = p_workspace and loc.inventory_location_id is not null
                join public.inventory_movements m on m.item_id = rx.inventory_item_id and m.location_id = loc.inventory_location_id
                left join public.inventory_lots l on l.id = m.lot_id
               where live and rx.workspace_id = p_workspace and rx.id = any(p_items) and rx.inventory_item_id is not null
                 and (m.lot_id is null or l.expiry_date is null or l.expiry_date >= current_date)
               group by rx.id, loc.id, m.lot_id
              union all
              -- otherwise: the reception ledger, per lot, expired lots left out
              select m.item_id, m.location_id, greatest(sum(m.quantity), 0)
                from clinic_reception.movements m
                join clinic_reception.lots lot on lot.id = m.lot_id
                join clinic_reception.items rx on rx.id = m.item_id
                join clinic_reception.locations loc on loc.id = m.location_id
               where m.workspace_id = p_workspace and m.item_id = any(p_items)
                 and (lot.expiry_date is null or lot.expiry_date >= current_date)
                 and not (live and rx.inventory_item_id is not null and loc.inventory_location_id is not null)
               group by m.item_id, m.location_id, m.lot_id) b
             group by b.item_id, b.location_id) s
     where s.qty > 0), '[]'::jsonb);
end $$;
revoke all on function public.clinic_reception_store_stock(uuid, uuid[]) from public, anon;
grant execute on function public.clinic_reception_store_stock(uuid, uuid[]) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $t$
declare ws constant uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'; own_uid uuid; rx_item uuid; rx_loc uuid; inv_item uuid; inv_loc uuid;
  ans jsonb; real_q numeric; got numeric; items uuid[]; bad text;
begin
  select a.user_id into own_uid from clinic_finance.owner_override xo join public.admins a on a.id = xo.admin_id where xo.scope = 'contracts' and a.active limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', own_uid::text, true);
  select rx.id, rx.inventory_item_id into rx_item, inv_item from clinic_reception.items rx where rx.workspace_id = ws and rx.inventory_item_id::text like '265a1460%';
  select l.id, l.inventory_location_id into rx_loc, inv_loc from clinic_reception.locations l where l.workspace_id = ws and l.id::text like '44fca436%';
  ans := public.clinic_reception_store_stock(ws, array[rx_item]);
  select coalesce(sum((e->>'quantity')::numeric), 0) into got from jsonb_array_elements(ans) e where (e->>'location_id')::uuid = rx_loc;
  select coalesce(sum(q), 0) into real_q from (select greatest(sum(m.quantity_delta), 0) q from public.inventory_movements m left join public.inventory_lots l on l.id = m.lot_id
     where m.item_id = inv_item and m.location_id = inv_loc and (m.lot_id is null or l.expiry_date is null or l.expiry_date >= current_date) group by m.lot_id) z;
  insert into ss_res(chk, ok, detail) values ('01 «سكين بروتيكتور» at 44fca436 = real balance', got = real_q and got > 0, 'answer ' || got || ' / real ' || real_q);
  -- 02: after the same sync «تنفيذ» runs, the answer equals the unexpired reception ledger, item by item, store by store
  perform clinic_reception.sync_stock(ws);
  select array_agg(distinct m.item_id) into items from (select m.item_id from clinic_reception.movements m where m.workspace_id = ws group by m.item_id, m.location_id having sum(m.quantity) > 0 limit 100) m;
  ans := public.clinic_reception_store_stock(ws, items);
  select string_agg(left(coalesce(a.item_id, r.item_id)::text, 8) || '@' || left(coalesce(a.location_id, r.location_id)::text, 8) || ' ' || coalesce(a.q, 0) || '/' || coalesce(r.q, 0), ', ')
    into bad
    from (select (e->>'item_id')::uuid item_id, (e->>'location_id')::uuid location_id, (e->>'quantity')::numeric q from jsonb_array_elements(ans) e) a
    full join (select item_id, location_id, sum(q) q from (select m.item_id, m.location_id, greatest(sum(m.quantity), 0) q from clinic_reception.movements m join clinic_reception.lots lot on lot.id = m.lot_id
                 where m.workspace_id = ws and m.item_id = any(items) and (lot.expiry_date is null or lot.expiry_date >= current_date) group by m.item_id, m.location_id, m.lot_id) y
                group by item_id, location_id having sum(q) > 0) r on r.item_id = a.item_id and r.location_id = a.location_id
   where coalesce(a.q, 0) <> coalesce(r.q, 0);
  insert into ss_res(chk, ok, detail) values ('02 answer = what «تنفيذ» can issue after its sync', bad is null, coalesce(cardinality(items), 0) || ' items' || coalesce('; differ: ' || left(bad, 300), ''));
  insert into ss_res(chk, ok, detail) values ('03 only item / store / quantity', not exists (select 1 from jsonb_array_elements(ans) e, jsonb_object_keys(e) k where k not in ('item_id', 'location_id', 'quantity')), 'keys checked');
  insert into ss_res(chk, ok, detail) values ('04 empty list', public.clinic_reception_store_stock(ws, array[]::uuid[]) = '[]'::jsonb, 'ok');
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $t$;
select chk, ok, detail from ss_res order by chk;
select '999 all checks' chk, bool_and(ok) ok, count(*) n from ss_res;
rollback;
