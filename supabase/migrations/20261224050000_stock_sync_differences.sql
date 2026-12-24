-- «إنهاء الزيارة» / «تنفيذ» / «تحصيل» first copy the stock to the reception side (clinic_reception.sync_stock). It asked the reception balance once per
-- lot × store, and the no-lot cost once per item × store, although almost nothing differs from one call to the next.
-- Now both balances are read once and the loop runs only over what differs. Every item is still synced, the same rows are written, and the lock on
-- the stock items and the price line at the end are untouched.
-- Rollback: supabase/rollbacks/20261224050000_stock_sync_differences.rollback.sql — live dry-run: tests/stock-sync-differences-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('clinic_reception.stock_sync_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.sync_stock(uuid)') is null then raise exception 'sync_stock مش موجودة'; end if;
end $$;
-- >>> body >>>
create table clinic_reception.stock_sync_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.stock_sync_saved_defs enable row level security;
revoke all on clinic_reception.stock_sync_saved_defs from public, anon, authenticated;
do $do$
declare d text := pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure); n int; r record;
begin
  insert into clinic_reception.stock_sync_saved_defs(name, def) values ('clinic_reception.sync_stock(uuid)', d);
  for r in select * from (values ($a$ for x in select rx.id item_id,loc.id location_id,l.id inventory_lot_id,l.lot_number,l.expiry_date,l.unit_cost,l.received_at,coalesce(sum(m.quantity_delta),0) quantity from clinic_reception.items rx join public.inventory_lots l on l.item_id=rx.inventory_item_id cross join clinic_reception.locations loc left join public.inventory_movements m on m.lot_id=l.id and m.location_id=loc.inventory_location_id where rx.workspace_id=p_workspace and loc.workspace_id=p_workspace and loc.inventory_location_id is not null group by rx.id,loc.id,l.id loop$a$, $b$ -- only the lots that differ (or are not here yet): the balances of both sides are read once, not once per lot and store (20261224050000)
 for x in select q.* from (select rx.id item_id,loc.id location_id,l.id inventory_lot_id,l.lot_number,l.expiry_date,l.unit_cost,l.received_at,coalesce(sum(m.quantity_delta),0) quantity from clinic_reception.items rx join public.inventory_lots l on l.item_id=rx.inventory_item_id cross join clinic_reception.locations loc left join public.inventory_movements m on m.lot_id=l.id and m.location_id=loc.inventory_location_id where rx.workspace_id=p_workspace and loc.workspace_id=p_workspace and loc.inventory_location_id is not null group by rx.id,loc.id,l.id) q
           left join clinic_reception.lots rl on rl.workspace_id=p_workspace and rl.inventory_lot_id=q.inventory_lot_id
           left join (select h0.lot_id,h0.location_id,sum(h0.quantity) quantity from clinic_reception.movements h0 where h0.workspace_id=p_workspace group by h0.lot_id,h0.location_id) h on h.lot_id=rl.id and h.location_id=q.location_id
          where rl.id is null or coalesce(h.quantity,0)<>q.quantity loop$b$),
    ($a$ for x in select rx.id item_id,loc.id location_id,coalesce(sum(m.quantity_delta),0) quantity,
            coalesce((select round(sum(m2.quantity_delta*m2.unit_cost)/nullif(sum(m2.quantity_delta),0),4) from public.inventory_movements m2
                       where m2.item_id=rx.inventory_item_id and m2.lot_id is null and m2.quantity_delta>0),0) unit_cost
           from clinic_reception.items rx cross join clinic_reception.locations loc
           join public.inventory_movements m on m.item_id=rx.inventory_item_id and m.lot_id is null and m.location_id=loc.inventory_location_id
          where rx.workspace_id=p_workspace and loc.workspace_id=p_workspace and loc.inventory_location_id is not null
          group by rx.id,rx.inventory_item_id,loc.id loop$a$, $b$ for x in select q.item_id,q.location_id,q.quantity,
            coalesce((select round(sum(m2.quantity_delta*m2.unit_cost)/nullif(sum(m2.quantity_delta),0),4) from public.inventory_movements m2
                       where m2.item_id=q.inventory_item_id and m2.lot_id is null and m2.quantity_delta>0),0) unit_cost
           from (select rx.id item_id,rx.inventory_item_id,loc.id location_id,coalesce(sum(m.quantity_delta),0) quantity
                   from clinic_reception.items rx cross join clinic_reception.locations loc
                   join public.inventory_movements m on m.item_id=rx.inventory_item_id and m.lot_id is null and m.location_id=loc.inventory_location_id
                  where rx.workspace_id=p_workspace and loc.workspace_id=p_workspace and loc.inventory_location_id is not null
                  group by rx.id,rx.inventory_item_id,loc.id) q
           left join clinic_reception.lots rl on rl.id=md5(p_workspace::text||':'||q.item_id::text||':unlotted')::uuid
           left join (select h0.lot_id,h0.location_id,sum(h0.quantity) quantity from clinic_reception.movements h0 where h0.workspace_id=p_workspace group by h0.lot_id,h0.location_id) h on h.lot_id=rl.id and h.location_id=q.location_id
          where rl.id is null or coalesce(h.quantity,0)<>q.quantity loop$b$)) v(a, b) loop
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'نقطة التعديل في sync_stock لقيتها % مرة — راجع', n; end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
  update clinic_reception.stock_sync_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = s.name::regprocedure);
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
