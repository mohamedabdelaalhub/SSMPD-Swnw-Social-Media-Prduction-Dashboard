-- Live dry-run of 20261210995000_reception_unlotted_stock — ONE transaction ending in ROLLBACK (no stock, posting or order stays).
-- After the body, acting as the owner (owner_override; role stays postgres): the reception sync now carries every linked item's no-lot
-- stock; «سكين بروتيكتور» (ITM-0000595) shows its 90 pcs at «فرعي مستلزمات تمريض» (44fca436); consuming 1 piece for the refused laser
-- order 90f8eb29 now works and is mirrored as a no-lot issue (balance 90 → 89); a re-sync adds nothing; lotted stock is unchanged.
-- Output: one table + «999 all checks». Ids (8 chars) / quantities only.
begin;
set local statement_timeout = '180s';
create temp table us_res(n serial, chk text, ok boolean, detail text) on commit drop;

-- >>> body >>>
set local lock_timeout = '5s';

create table clinic_reception.unlotted_stock_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.unlotted_stock_saved_defs enable row level security;
revoke all on clinic_reception.unlotted_stock_saved_defs from public, anon, authenticated;

alter table clinic_reception.lots add column inventory_unlotted boolean not null default false;

do $$
declare d text; n int;
  sa text := ' end loop;
 -- Highest purchase cost is a pricing reference, not a retrospective cost revaluation.';
  sb text := ' end loop;
 -- no-lot stock (an item without lot tracking received without a lot number): ONE reception lot per item stands for it (20261210995000)
 for x in select rx.id item_id,loc.id location_id,coalesce(sum(m.quantity_delta),0) quantity,
            coalesce((select round(sum(m2.quantity_delta*m2.unit_cost)/nullif(sum(m2.quantity_delta),0),4) from public.inventory_movements m2
                       where m2.item_id=rx.inventory_item_id and m2.lot_id is null and m2.quantity_delta>0),0) unit_cost
           from clinic_reception.items rx cross join clinic_reception.locations loc
           join public.inventory_movements m on m.item_id=rx.inventory_item_id and m.lot_id is null and m.location_id=loc.inventory_location_id
          where rx.workspace_id=p_workspace and loc.workspace_id=p_workspace and loc.inventory_location_id is not null
          group by rx.id,rx.inventory_item_id,loc.id loop
  l:=md5(p_workspace::text||'':''||x.item_id::text||'':unlotted'')::uuid;
  if not exists(select 1 from clinic_reception.lots where id=l) then
   if x.quantity<=0 then continue;end if;
   insert into clinic_reception.lots(id,workspace_id,item_id,number,expiry_date,unit_cost,inventory_lot_id,received_at,inventory_unlotted) values(l,p_workspace,x.item_id,''بدون تشغيلة'',null,greatest(x.unit_cost,0),null,now(),true);
  end if;
  select coalesce(sum(quantity),0) into current_qty from clinic_reception.movements where workspace_id=p_workspace and lot_id=l and location_id=x.location_id;
  if current_qty<>x.quantity then insert into clinic_reception.movements(workspace_id,item_id,location_id,lot_id,kind,quantity,unit_cost,source_id,actor_id) values(p_workspace,x.item_id,x.location_id,l,''count'',x.quantity-current_qty,greatest(x.unit_cost,0),null,public.my_admin_id());end if;
 end loop;
 -- Highest purchase cost is a pricing reference, not a retrospective cost revaluation.';
  ma text := ' if lot.inventory_lot_id is null then raise exception ''التشغيلة غير مربوطة بالمخزون الفعلي'';end if;';
  mb text := ' if lot.inventory_lot_id is null and not coalesce(lot.inventory_unlotted,false) then raise exception ''التشغيلة غير مربوطة بالمخزون الفعلي'';end if;';
begin
  d := pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure);
  n := (length(d) - length(replace(d, sa, ''))) / length(sa);
  if n <> 1 then raise exception 'sync_stock anchor found % times (expected 1)', n; end if;
  insert into clinic_reception.unlotted_stock_saved_defs values ('clinic_reception.sync_stock(uuid)', d);
  execute replace(d, sa, sb);

  d := pg_get_functiondef('clinic_reception.mirror_stock()'::regprocedure);
  n := (length(d) - length(replace(d, ma, ''))) / length(ma);
  if n <> 1 then raise exception 'mirror_stock anchor found % times (expected 1)', n; end if;
  insert into clinic_reception.unlotted_stock_saved_defs values ('clinic_reception.mirror_stock()', d);
  execute replace(d, ma, mb);
end $$;

notify pgrst, 'reload schema';
-- <<< body <<<

do $t$
declare ws constant uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'; own_uid uuid; rx_item uuid; rx_loc uuid; inv_item uuid; inv_loc uuid; ord uuid;
  err text; c numeric; nl_before numeric; nl_after numeric; rows_before bigint; rows_after bigint; lotted_before numeric; lotted_after numeric; q numeric; k int;
begin
  select a.user_id into own_uid from clinic_finance.owner_override xo join public.admins a on a.id = xo.admin_id where xo.scope = 'contracts' and a.active limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', own_uid::text, true);
  select rx.id, rx.inventory_item_id into rx_item, inv_item from clinic_reception.items rx where rx.workspace_id = ws and rx.inventory_item_id::text like '265a1460%';
  select l.id, l.inventory_location_id into rx_loc, inv_loc from clinic_reception.locations l where l.workspace_id = ws and l.id::text like '44fca436%';
  select o.id into ord from clinic_reception.orders o where o.id::text like '90f8eb29%';
  select coalesce(sum(m.quantity), 0) into lotted_before from clinic_reception.movements m join clinic_reception.lots l on l.id = m.lot_id where l.workspace_id = ws and not l.inventory_unlotted;
  perform clinic_reception.sync_stock(ws);
  select coalesce(sum(m.quantity), 0) into lotted_after from clinic_reception.movements m join clinic_reception.lots l on l.id = m.lot_id where l.workspace_id = ws and not l.inventory_unlotted;
  insert into us_res(chk, ok, detail) values ('01 lotted reception stock unchanged by the sync', lotted_before = lotted_after, lotted_before || ' -> ' || lotted_after);
  select count(*) into k from clinic_reception.lots where workspace_id = ws and inventory_unlotted;
  insert into us_res(chk, ok, detail) values ('02 «بدون تشغيلة» reception lots created', k >= 1, k || ' items');
  select coalesce(sum(m.quantity), 0) into q from clinic_reception.movements m join clinic_reception.lots l on l.id = m.lot_id where l.inventory_unlotted and m.item_id = rx_item and m.location_id = rx_loc;
  nl_before := public.inventory_location_balance(inv_loc, inv_item, null, false);
  insert into us_res(chk, ok, detail) values ('03 «سكين بروتيكتور» visible at 44fca436 = its no-lot stock', q = nl_before and q > 0, 'reception ' || q || ' / inventory no-lot ' || nl_before);
  insert into us_res(chk, ok, detail)
  select '04 every no-lot item now visible', bool_and(rq = iq), string_agg(left(item::text, 8) || ' ' || rq || '/' || iq, ', ')
    from (select l.item_id item, coalesce((select sum(m.quantity) from clinic_reception.movements m where m.lot_id = l.id), 0) rq,
                 (select coalesce(sum(im.quantity_delta), 0) from public.inventory_movements im join clinic_reception.locations loc on loc.inventory_location_id = im.location_id and loc.workspace_id = ws
                   where im.item_id = (select inventory_item_id from clinic_reception.items where id = l.item_id) and im.lot_id is null) iq
            from clinic_reception.lots l where l.workspace_id = ws and l.inventory_unlotted) z;
  -- the refused laser execute: consume 1 piece for order 90f8eb29
  begin c := clinic_reception.consume(ws, rx_item, rx_loc, 1, 'included', ord); exception when others then err := sqlerrm; end;
  nl_after := public.inventory_location_balance(inv_loc, inv_item, null, false);
  insert into us_res(chk, ok, detail) values ('05 consume 1 for the laser order now works', err is null, coalesce(err, 'cost ' || c));
  insert into us_res(chk, ok, detail) values ('06 mirrored as a no-lot issue (balance -1)', nl_after = nl_before - 1
     and exists (select 1 from public.inventory_movements where item_id = inv_item and location_id = inv_loc and lot_id is null and reference_type = 'reception' and quantity_delta = -1),
     nl_before || ' -> ' || nl_after);
  select count(*) into rows_before from clinic_reception.movements where workspace_id = ws;
  perform clinic_reception.sync_stock(ws);
  select count(*) into rows_after from clinic_reception.movements where workspace_id = ws;
  insert into us_res(chk, ok, detail) values ('07 a re-sync adds nothing', rows_after = rows_before, rows_before || ' -> ' || rows_after);
  err := null;
  begin c := clinic_reception.consume(ws, rx_item, rx_loc, 100000, 'included', ord); exception when others then err := sqlerrm; end;
  insert into us_res(chk, ok, detail) values ('08 more than the stock still refused', err like '%غير كاف%', coalesce(left(err, 120), 'no error'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $t$;
select chk, ok, detail from us_res order by chk;
select '999 all checks' chk, bool_and(ok) ok, count(*) n from us_res;
rollback;
