-- «نظرة على المخزن» opens on all the stores, one clear row per store (the owner approved building the draft on 2026-12-28).
-- One read-only function, public.inventory_stores_overview(). It writes nothing; no table, trigger, policy or existing function changes.
-- Who and what: exactly what public.inventory_workspace_snapshot(store) already gives the same person, store by store.
--   Stores: the active ones where inventory_location_can(store, 'view'); nobody else's store is named or counted.
--   Money (value at cost, recorded sales profit): only in a store the person manages AND only for a cost viewer (clinic_reception.can_see_cost), else null.
-- Every figure but one is the one the screen shows for that store, active items only. The exception is «عند الحد الأدنى»: a minimum is set and the store's balance is at or
--   below it, for the items that ever had a movement in the store; the one-store screen also counts the items it never held. Near expiry = the earliest batch with stock ends within 30 days or has ended; the profit is over the store's
--   last 500 movements and the counts over its last 150 sessions, the limits of the snapshot.
-- The total is the sum of the rows (each rounded to 2 decimals first, so what is read adds up). Requests belong to no store, so they are counted once.
-- Rollback: supabase/rollbacks/20261228150000_store_overview_all.rollback.sql · Live dry-run: tests/store-overview-all-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.inventory_stores_overview()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.inventory_location_can(uuid,text)') is null or to_regprocedure('clinic_reception.can_see_cost()') is null
     or to_regprocedure('public.inventory_workspace_snapshot(uuid)') is null then raise exception 'مكونات المخزون مش موجودة'; end if;
end $$;

create function public.inventory_stores_overview() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); see boolean; today date := (now() at time zone 'Africa/Cairo')::date; stores jsonb; near jsonb; pending bigint; active_items bigint;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  if not exists (select 1 from public.inventory_locations l where public.inventory_location_can(l.id, 'view')) then
    raise exception 'لم تُحدد مسؤوليات مخازن لهذا الحساب' using errcode = '42501'; end if;
  see := clinic_reception.can_see_cost();

  with loc as materialized (
    select l.id, l.name, l.kind, b.name branch_name, public.inventory_location_can(l.id, 'manage') manage
      from public.inventory_locations l left join public.inventory_branches b on b.id = l.branch_id
     where l.active and public.inventory_location_can(l.id, 'view')),
  bal as materialized (   -- the same balance and the same average cost as inventory_location_balance / inventory_location_cost
    select m.location_id, m.item_id, sum(m.quantity_delta) q, greatest(0, coalesce(sum(m.quantity_delta * m.unit_cost) / nullif(sum(m.quantity_delta), 0), 0)) cost
      from public.inventory_movements m join loc on loc.id = m.location_id join public.inventory_items i on i.id = m.item_id and i.active
     group by m.location_id, m.item_id),
  stock as (select location_id, count(*) filter (where q > 0) in_stock, round(sum(q * cost), 2) value from bal group by location_id),
  low as (   -- only an item the store has or had (a movement of it there), so a store that never held anything shows none
    select bal.location_id id, count(*) n from bal join public.inventory_items i on i.id = bal.item_id
     where i.minimum_quantity > 0 and bal.q <= i.minimum_quantity group by bal.location_id),
  lot as (
    select m.location_id, m.item_id, t.expiry_date
      from public.inventory_movements m join loc on loc.id = m.location_id join public.inventory_items i on i.id = m.item_id and i.active
      join public.inventory_lots t on t.id = m.lot_id and t.item_id = m.item_id
     where t.expiry_date is not null group by m.location_id, m.item_id, t.id, t.expiry_date having sum(m.quantity_delta) > 0),
  soon as (select location_id, item_id, min(expiry_date) expiry from lot group by location_id, item_id having min(expiry_date) <= today + 30),
  rows as (
    select loc.*, coalesce(stock.in_stock, 0) in_stock, coalesce(low.n, 0) low, (select count(*) from soon where soon.location_id = loc.id) expiring,
           (select count(*) from (select s.status, s.assigned_to from public.inventory_count_sessions s where s.location_id = loc.id and (loc.manage or s.assigned_to = me)
                                   order by s.created_at desc limit 150) c where c.status = 'open') counts,
           case when loc.manage and see then coalesce(stock.value, 0) end value,
           case when loc.manage and see then (select round(coalesce(sum(p.profit_amount) filter (where p.movement_type = 'sale'), 0), 2)
             from (select m.movement_type, m.profit_amount from public.inventory_movements m where m.location_id = loc.id order by m.created_at desc limit 500) p) end profit
      from loc left join stock on stock.location_id = loc.id left join low on low.id = loc.id)
  select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'kind', r.kind, 'branch_name', r.branch_name, 'in_stock', r.in_stock, 'low', r.low, 'expiring', r.expiring,
                                      'counts', r.counts, 'value', r.value, 'profit', r.profit) order by r.kind, r.name),
         (select coalesce(jsonb_agg(jsonb_build_object('item_id', x.item_id, 'expiry_date', x.expiry) order by x.expiry, x.item_id), '[]')
            from (select item_id, min(expiry) expiry from soon group by item_id) x)
    into stores, near from rows r;

  -- requests belong to no store: everyone's for whoever manages a store, else the person's own (the same 250 the screen receives)
  select count(*) into pending from (
    select r.status, r.staff_supply from public.inventory_requests r
     where r.requester_id = me or exists (select 1 from public.inventory_locations l where l.active and public.inventory_location_can(l.id, 'manage'))
     order by r.requested_at desc limit 250) q where q.status = 'pending' and not q.staff_supply;
  select count(*) into active_items from public.inventory_items where active;

  return jsonb_build_object('today', today, 'can_see_cost', see, 'items', active_items, 'pending', pending, 'stores', stores, 'expiry', near,
    'total', (select jsonb_build_object('low', sum((s->>'low')::int), 'expiring', sum((s->>'expiring')::int), 'counts', sum((s->>'counts')::int),
        'value', sum((s->>'value')::numeric), 'profit', sum((s->>'profit')::numeric), 'cost_stores', count(s->>'value')) from jsonb_array_elements(stores) s));
end $$;
revoke all on function public.inventory_stores_overview() from public, anon;
grant execute on function public.inventory_stores_overview() to authenticated;
-- <<< body <<<

notify pgrst, 'reload schema';
commit;
