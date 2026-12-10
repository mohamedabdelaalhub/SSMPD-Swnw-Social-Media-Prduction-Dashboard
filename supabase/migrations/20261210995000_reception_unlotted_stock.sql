-- Reception sees stock received WITHOUT a lot (owner report 2026-12-10, via the main chat: a laser session refused «المخزون المتاح غير كاف
-- أو منتهي الصلاحية» for «سكين بروتيكتور», 90 pcs in stock). clinic_reception.sync_stock copies public stock to the reception side only
-- through public.inventory_lots, and clinic_reception.mirror_stock refuses a reception lot that has no inventory lot — so an item without
-- lot tracking (198 of 241 active items) is invisible to reception as soon as it is received without a lot number.
-- Change — additive, the lotted path byte-identical:
--   * clinic_reception.lots.inventory_unlotted (default false): marks the ONE reception lot per item that stands for the item's no-lot stock
--     (id = md5(workspace:item:unlotted), number «بدون تشغيلة», no expiry, cost = the weighted cost of the item's no-lot receipts);
--   * sync_stock: after the existing lot loop, the same «count» sync for each item's no-lot balance at each mapped store (source NULL →
--     never mirrored back, exactly like the lotted sync rows);
--   * mirror_stock: such a lot is allowed; its movement goes to public.inventory_movements with lot_id NULL, and the existing balance check
--     (inventory_location_balance(store, item, NULL, false)) checks the no-lot balance.
-- clinic_reception.consume / the cost postings / the execute rules are unchanged (they already work per reception lot).
-- In-place text patch (each anchor exactly once, old bodies saved for the exact rollback).
-- Rollback: supabase/rollbacks/20261210995000_reception_unlotted_stock.rollback.sql — live dry-run: tests/reception-unlotted-stock-live-rollback.sql
begin;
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
commit;
