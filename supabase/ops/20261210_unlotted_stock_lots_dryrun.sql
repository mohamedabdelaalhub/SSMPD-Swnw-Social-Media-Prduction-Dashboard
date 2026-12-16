-- Unlotted stock → a lot (owner report 2026-12-10, via the main chat): a laser session could not be executed — «سكين بروتيكتور»
-- (ITM-0000595, 90 pcs): «المخزون المتاح غير كاف أو منتهي الصلاحية». Root cause: clinic_reception.sync_stock copies public stock to the
-- reception side ONLY through public.inventory_lots; stock received without a lot (track_lots=false, lot_id NULL) never reaches it, so
-- clinic_reception.consume() sees 0. Live read 2026-12-10: 4 reception-linked items, 111 pcs, are in that state.
-- Data fix — quantities, costs and accounting untouched: for each such item ONE internal lot (lot_number «INT-<uuid>», lot_code_missing
-- = true — the existing convention for a lot without a printed code; no expiry, as allowed for an item without lot tracking; unit cost =
-- the weighted cost of its no-lot receipts), and the item's existing no-lot movements are re-pointed to it (UPDATE lot_id only — no new
-- movement, so no posting trigger fires). Then the same sync every reception command runs. Recorded in clinic_reception.unlotted_lots_fix
-- (+ one clinic_reception.audit row per item) for the exact rollback. The code fix for future unlotted receipts is separate.
-- DRY-RUN: ends with ROLLBACK. Output: PASS/FAIL rows (item codes / names / ids / quantities — no patient data).
begin;
set local lock_timeout = '5s';
create temp table ul(n serial, step text, ok boolean, detail text) on commit drop;
do $ul$
declare
  ws constant uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3';
  own uuid; own_uid uuid; r record; lid uuid; ids uuid[]; recv numeric; cost numeric; first_at timestamptz;
  bal_before text; bal_after text; tot_before text; tot_after text; lines_before bigint; lines_after bigint; n int := 0; code text;
  rx_qty text;
begin
  if to_regclass('clinic_reception.unlotted_lots_fix') is not null then raise exception 'تم تطبيق هذا الملف من قبل (unlotted_lots_fix موجود)'; end if;
  select xo.admin_id, a.user_id into own, own_uid from clinic_finance.owner_override xo join public.admins a on a.id = xo.admin_id
   where xo.scope = 'contracts' and a.active and a.user_id is not null limit 1;
  if own is null then raise exception 'حساب المالك (owner_override) مش موجود'; end if;
  -- sync_stock / audit write actor ids through my_admin_id(): act as the owner (the role stays the script owner)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', own_uid::text, true);
  create table clinic_reception.unlotted_lots_fix(lot_id uuid primary key, item_id uuid not null, movement_ids uuid[] not null,
    lot_unit_cost numeric not null, created_at timestamptz not null default now());
  alter table clinic_reception.unlotted_lots_fix enable row level security;
  revoke all on clinic_reception.unlotted_lots_fix from public, anon, authenticated;
  select count(*) into lines_before from clinic_finance.lines;
  -- the items: linked to the live Sono reception workspace, with a positive balance WITHOUT a lot at a mapped location
  for r in
    select distinct i.id item_id, i.name, coalesce(to_jsonb(i)->>'code', to_jsonb(i)->>'item_code', to_jsonb(i)->>'sku', left(i.id::text, 8)) code, i.track_lots
      from clinic_reception.items rx
      join public.inventory_items i on i.id = rx.inventory_item_id
      join (select m.item_id, m.location_id from public.inventory_movements m where m.lot_id is null group by 1, 2 having sum(m.quantity_delta) > 0) s on s.item_id = i.id
      join clinic_reception.locations l on l.inventory_location_id = s.location_id and l.workspace_id = ws
     where rx.workspace_id = ws
     order by 3
  loop
    select string_agg(left(m.location_id::text, 8) || ' no-lot ' || sum_nl || ' / lot ' || sum_l, ' ; ' order by m.location_id) into bal_before
      from (select location_id, sum(quantity_delta) filter (where lot_id is null) sum_nl, coalesce(sum(quantity_delta) filter (where lot_id is not null), 0) sum_l
              from public.inventory_movements where item_id = r.item_id group by location_id) m;
    select string_agg(left(location_id::text, 8) || '=' || q, ',' order by location_id) into tot_before
      from (select location_id, sum(quantity_delta) q from public.inventory_movements where item_id = r.item_id group by 1) t;
    select array_agg(id order by occurred_at, id), sum(quantity_delta) filter (where quantity_delta > 0),
           round(sum(quantity_delta * unit_cost) filter (where quantity_delta > 0) / nullif(sum(quantity_delta) filter (where quantity_delta > 0), 0), 2),
           min(occurred_at)
      into ids, recv, cost, first_at
      from public.inventory_movements where item_id = r.item_id and lot_id is null;
    if recv is null or recv <= 0 then raise exception 'الصنف % مالوش وارد من غير تشغيلة — راجع', r.code; end if;
    insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, supplier_name, received_at, created_by, lot_code_missing)
    values (r.item_id, 'INT-' || gen_random_uuid()::text, null, recv, coalesce(cost, 0), '', coalesce(first_at, now()), own, true)
    returning id into lid;
    update public.inventory_movements set lot_id = lid where id = any(ids) and lot_id is null;
    get diagnostics n = row_count;
    if n <> cardinality(ids) then raise exception 'الصنف %: اتعدّل % حركة من %', r.code, n, cardinality(ids); end if;
    insert into clinic_reception.unlotted_lots_fix values (lid, r.item_id, ids, coalesce(cost, 0));
    select string_agg(left(m.location_id::text, 8) || ' no-lot ' || coalesce(sum_nl, 0) || ' / lot ' || sum_l, ' ; ' order by m.location_id) into bal_after
      from (select location_id, sum(quantity_delta) filter (where lot_id is null) sum_nl, coalesce(sum(quantity_delta) filter (where lot_id is not null), 0) sum_l
              from public.inventory_movements where item_id = r.item_id group by location_id) m;
    select string_agg(left(location_id::text, 8) || '=' || q, ',' order by location_id) into tot_after
      from (select location_id, sum(quantity_delta) q from public.inventory_movements where item_id = r.item_id group by 1) t;
    insert into ul(step, ok, detail) values ('1 ' || r.code || ' ' || r.name, tot_before = tot_after,
      'track_lots ' || r.track_lots || '; lot ' || left(lid::text, 8) || ' (INT, no expiry) qty ' || recv || ' cost ' || coalesce(cost, 0) ||
      '; movements ' || cardinality(ids) || '; per location before [' || bal_before || '] after [' || bal_after || ']; totals unchanged: ' || (tot_before = tot_after));
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (ws, own, 'unlotted_stock_lot', lid, jsonb_build_object('item_id', r.item_id, 'code', r.code, 'movements', cardinality(ids), 'quantity', recv,
            'unit_cost', coalesce(cost, 0), 'reason', 'الرصيد من غير تشغيلة مكانش بيوصل للاستقبال (تنفيذ ليزر اترفض «المخزون المتاح غير كاف») — المالك 2026-12-10'));
  end loop;
  select count(*) into n from clinic_reception.unlotted_lots_fix;
  insert into ul(step, ok, detail) values ('2 items fixed', n > 0, n::text);
  select count(*) into lines_after from clinic_finance.lines;
  insert into ul(step, ok, detail) values ('3 no accounting line written', lines_after = lines_before, lines_before || ' -> ' || lines_after);
  -- the reception side picks the lots up (the same sync every reception command runs first)
  perform clinic_reception.sync_stock(ws);
  for r in select f.item_id, rx.id rx_item, coalesce(to_jsonb(i)->>'code', left(i.id::text, 8)) code from clinic_reception.unlotted_lots_fix f
             join clinic_reception.items rx on rx.inventory_item_id = f.item_id and rx.workspace_id = ws join public.inventory_items i on i.id = f.item_id loop
    select string_agg(left(m.location_id::text, 8) || '=' || q, ',' order by m.location_id) into rx_qty
      from (select location_id, sum(quantity) q from clinic_reception.movements where item_id = r.rx_item group by 1 having sum(quantity) <> 0) m;
    insert into ul(step, ok, detail) values ('4 reception now sees ' || r.code, rx_qty is not null, coalesce(rx_qty, 'nothing'));
  end loop;
  select count(*) into lines_after from clinic_finance.lines;
  insert into ul(step, ok, detail) values ('5 still no accounting line after the sync', lines_after = lines_before, lines_before || ' -> ' || lines_after);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $ul$;
-- dry-run only: the refused execute now passes — consume 1 piece of «سكين بروتيكتور» for the laser order (rolled back)
do $pr$
declare ws constant uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'; own_uid uuid; rx_item uuid; rx_loc uuid; ord uuid; err text; c numeric; inv_after numeric;
begin
  select a.user_id into own_uid from clinic_finance.owner_override xo join public.admins a on a.id = xo.admin_id where xo.scope = 'contracts' limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', own_uid::text, true);
  select rx.id into rx_item from clinic_reception.items rx where rx.workspace_id = ws and rx.inventory_item_id::text like '265a1460%';
  select l.id into rx_loc from clinic_reception.locations l where l.workspace_id = ws and l.id::text like '44fca436%';
  select o.id into ord from clinic_reception.orders o where o.id::text like '90f8eb29%';
  begin c := clinic_reception.consume(ws, rx_item, rx_loc, 1, 'included', ord); exception when others then err := sqlerrm; end;
  select public.inventory_location_balance((select inventory_location_id from clinic_reception.locations where id = rx_loc), (select inventory_item_id from clinic_reception.items where id = rx_item), null, true) into inv_after;
  insert into ul(step, ok, detail) values ('6 consume 1 «سكين بروتيكتور» at 44fca436 for order 90f8eb29 (rolled back)', err is null,
    coalesce(err, 'cost ' || c || '; inventory balance at that store now ' || inv_after));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $pr$;
select step, ok, detail from ul order by n;
select '999 all' step, bool_and(ok) ok, count(*) n from ul;
rollback;
