-- «مخزن الصرف» shows whether the supply is there (owner 2026-12-11, via the main chat: «عايز في الاستقبال لما يجي يختار مخزن يظهر له
-- الحالة، هل الصنف اللي هو بيدور عليه ده موجود ولا لا، بحيث ان هو يقدر يختار مخزن تاني»).
-- New READ-ONLY function, additive, nothing else changes:
--   public.clinic_reception_store_stock(ws, item ids) → [{item_id, location_id, quantity}] — how much of each reception item can be issued now
--   from each reception store (quantity > 0 only; no cost, no lot numbers, no other column).
--   * live workspace, item and store linked to the real inventory: the real balance (public.inventory_movements) — exactly what
--     clinic_reception.sync_stock brings into reception right before «تنفيذ» / «مستلزمات الزيارة» consume — per lot, expired lots left out
--     (clinic_reception.consume skips them), no-lot stock counted (20261210995000). So a receipt or transfer made after the page loaded counts.
--   * anything else (trial workspace, an unlinked item or store): the reception ledger itself (what clinic_reception.consume reads).
--   Access: clinic_reception.access(ws,'view') — the same members who already get «stock» (quantities) in clinic_reception_snapshot.
-- Rollback: supabase/rollbacks/20261211400000_reception_store_stock.rollback.sql — live dry-run: tests/reception-store-stock-live-rollback.sql
begin;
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
commit;
