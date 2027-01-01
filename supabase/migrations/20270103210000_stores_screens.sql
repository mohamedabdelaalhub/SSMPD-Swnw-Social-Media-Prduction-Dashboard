-- «المخازن» (via the main chat, 2026-12-26: the owner approved the picture and the draft).
-- New: inventory_stores(list | stock | save). Quantities and costs come from the stock movements; nothing here writes a movement or an entry.
--   list, stock: whoever may see costs (accountant, financial manager, general manager, super_admin). The financial manager and the two managers read
--     every store, because they add and rename them; an accountant reads the stores already open to them, and no comparison with the books.
--   save: adding a store, its name and its notes: financial manager, general manager, super_admin. Its kind, stopping it and running it again: general
--     manager and super_admin. A store stops only when it is empty and nothing is waiting on it. The branch does not change after adding.
-- Only the branch the reader is working in (branch_read_ids; a store without a branch belongs to the main one): two entities are never on one screen, and the books figure is of the same branch.
-- inventory_save_structure and inventory_rename_structure stay as they are. No account per store here (it waits for a real count).
-- Rollback: supabase/rollbacks/20270103210000_stores_screens.rollback.sql. Live dry-run: tests/stores-screens-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.inventory_stores(text, jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.inventory_movements') is null or to_regclass('public.inventory_audit_events') is null or to_regclass('public.inventory_transfers') is null
     or to_regprocedure('public.inventory_location_can(uuid, text)') is null or to_regprocedure('public.inventory_is_manager()') is null
     or to_regprocedure('clinic_reception.can_see_cost()') is null or to_regprocedure('public.branch_read_ids()') is null or to_regclass('hospital.service_stores') is null or to_regclass('lab_rad.stores') is null then raise exception 'مكونات المخزون غير موجودة'; end if;
end $$;

alter table public.inventory_locations add column notes text not null default '' check (length(notes) <= 500);

-- why a store cannot stop now; null = it can. The caller holds the row «for update», so no movement can arrive between the check and the stop.
create function clinic_finance.store_busy(p_store uuid) returns text language sql stable security definer set search_path = '' as $$
  select case
    when (select l.kind = 'central' from public.inventory_locations l where l.id = p_store) then 'هذا هو المخزن المركزي، ولا يمكن إيقافه'
    when exists (select 1 from public.inventory_movements m where m.location_id = p_store group by m.item_id, m.lot_id having sum(m.quantity_delta) <> 0) then 'المخزن به بضاعة. انقلها إلى مخزن آخر أولًا'
    when exists (select 1 from public.inventory_transfers t where p_store in (t.source_id, t.destination_id) and t.status not in ('received', 'rejected', 'cancelled')) then 'يوجد نقل أصناف من المخزن أو إليه لم يكتمل'
    when exists (select 1 from public.inventory_count_sessions s where s.location_id = p_store and s.status in ('open', 'submitted')) then 'يوجد جرد مفتوح على المخزن'
    when exists (select 1 from public.inventory_count_schedules s where s.location_id = p_store and s.active) then 'يوجد جرد دوري مفعّل على المخزن. أوقفه أولًا'
    when exists (select 1 from public.inventory_import_batches b where b.location_id = p_store and b.status = 'pending') then 'يوجد ملف أرصدة بانتظار الاعتماد على المخزن'
    when exists (select 1 from public.inventory_requests q where q.supply_location_id = p_store and q.status in ('pending', 'approved', 'partial')) then 'يوجد طلب صرف مفتوح من المخزن'
    when exists (select 1 from clinic_reception.open_packs o where o.location_id = p_store and o.closed_at is null) then 'توجد عبوة مفتوحة في المخزن. أغلقها أولًا'
    when exists (select 1 from clinic_reception.consume_locations c where c.location_id = p_store) or exists (select 1 from clinic_reception.locations c where c.inventory_location_id = p_store)
      then 'المخزن مرتبط بصرف المستلزمات في الاستقبال. غيّر الربط أولًا'
    when exists (select 1 from hospital.service_stores h where h.location_id = p_store) or exists (select 1 from lab_rad.stores h where h.location_id = p_store)
      then 'المخزن مرتبط بأحد أقسام المستشفى. غيّر الربط أولًا' end
$$;
revoke all on function clinic_finance.store_busy(uuid) from public, anon, authenticated;

create function public.inventory_stores(p_action text, p jsonb default '{}') returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me uuid := public.my_admin_id();
  boss boolean := public.inventory_is_manager();
  fin boolean := public.inventory_is_manager() or public.has_role('financial_manager');
  br uuid[] := public.branch_read_ids(); home uuid := public.default_branch_id();   -- br null = every branch
  s public.inventory_locations%rowtype;
  v_id uuid; v_name text; v_notes text; v_main boolean; v_active boolean; v_branch uuid; why text;
begin
  if me is null or not exists (select 1 from public.admins a where a.id = me and a.active) or not clinic_reception.can_see_cost() then
    raise exception 'المخازن وقيمتها للمحاسب والمدير المالي والمدير العام'; end if;

  if p_action = 'list' then
    return (
      with bal as (
        select m.location_id, m.item_id, sum(m.quantity_delta) q, case when sum(m.quantity_delta) > 0 then greatest(0, sum(m.quantity_delta * m.unit_cost)) else 0 end v
          from public.inventory_movements m group by m.location_id, m.item_id, m.lot_id),
      tot as (select b.location_id, round(sum(b.v), 2) v, count(distinct b.item_id) filter (where b.q <> 0) items from bal b group by b.location_id),
      seen as (select l.*, b.name branch, coalesce(t.v, 0) v, coalesce(t.items, 0) items from public.inventory_locations l left join public.inventory_branches b on b.id = l.branch_id left join tot t on t.location_id = l.id
                where (fin or public.inventory_location_can(l.id, 'view')) and (br is null or coalesce(l.branch_id, home) = any(br)))
      select jsonb_build_object(
        'stores', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'branch_id', x.branch_id, 'branch', x.branch, 'central', x.kind = 'central', 'main', x.is_main, 'active', x.active,
            'notes', x.notes, 'value', x.v, 'items', x.items) order by x.active desc, x.kind = 'central' desc, x.is_main desc, x.branch, x.name) from seen x), '[]'),
        'value', coalesce((select sum(x.v) from seen x), 0), 'all', fin,
        'moving', case when fin then (select greatest(0, -coalesce(round(sum(m.quantity_delta * m.unit_cost), 2), 0)) from public.inventory_movements m join public.inventory_locations l on l.id = m.location_id
            left join public.inventory_transfers t on m.reference_type = 'transfer' and t.id = m.reference_id left join public.inventory_locations f on f.id = t.source_id
           where m.movement_type in ('transfer_out', 'transfer_in') and (br is null or coalesce(f.branch_id, case when f.id is null then l.branch_id end, home) = any(br))) end,
        'ledger', case when fin then (select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where l.account = '1131' and (br is null or coalesce(e.branch_id, home) = any(br))) end,
        'can_save', fin, 'can_stop', boss,
        'branches', case when fin then coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name) from public.inventory_branches b where b.active and (br is null or b.id = any(br))), '[]') else '[]'::jsonb end));

  elsif p_action = 'stock' then
    select * into s from public.inventory_locations l where l.id = nullif(p->>'id', '')::uuid and (fin or public.inventory_location_can(l.id, 'view')) and (br is null or coalesce(l.branch_id, home) = any(br));
    if not found then raise exception 'المخزن غير موجود أو غير مسموح لك بعرضه'; end if;
    return (
      with lots as (
        select m.item_id, m.lot_id, sum(m.quantity_delta) q, case when sum(m.quantity_delta) > 0 then greatest(0, sum(m.quantity_delta * m.unit_cost)) else 0 end v
          from public.inventory_movements m where m.location_id = s.id group by m.item_id, m.lot_id having sum(m.quantity_delta) <> 0),
      lines as (select x.item_id, t.expiry_date, sum(x.q) q, sum(x.v) v from lots x left join public.inventory_lots t on t.id = x.lot_id group by x.item_id, t.expiry_date)
      select jsonb_build_object('id', s.id, 'name', s.name, 'branch', (select b.name from public.inventory_branches b where b.id = s.branch_id), 'active', s.active, 'at', now(),
        'value', coalesce((select round(sum(x.v), 2) from lots x), 0), 'items', (select count(distinct x.item_id) from lots x),
        'rows', coalesce((select jsonb_agg(jsonb_build_object('item', i.name, 'code', i.sku, 'unit', i.base_unit, 'expiry', y.expiry_date, 'quantity', y.q,
            'cost', case when y.q > 0 then round(y.v / y.q, 2) else 0 end, 'value', round(y.v, 2)) order by i.name, y.expiry_date nulls last)
          from lines y join public.inventory_items i on i.id = y.item_id), '[]')));

  elsif p_action = 'save' then
    if not fin then raise exception 'إضافة المخازن وتعديلها للمدير المالي والمدير العام'; end if;
    v_id := nullif(p->>'id', '')::uuid; v_name := regexp_replace(btrim(coalesce(p->>'name', '')), '\s+', ' ', 'g'); v_notes := btrim(coalesce(p->>'notes', ''));
    if length(v_name) not between 2 and 120 then raise exception 'اكتب اسم المخزن (من حرفين إلى 120 حرف)'; end if;
    if length(v_notes) > 500 then raise exception 'الملاحظات أطول من 500 حرف'; end if;
    if v_id is null then
      v_branch := nullif(p->>'branch', '')::uuid; v_main := coalesce((p->>'main')::boolean, false);
      if not exists (select 1 from public.inventory_branches b where b.id = v_branch and b.active and (br is null or b.id = any(br))) then raise exception 'اختر الفرع'; end if;
      insert into public.inventory_locations(branch_id, name, kind, is_main, notes) values (v_branch, v_name, 'substore', v_main, v_notes) returning id into v_id;
      insert into public.inventory_audit_events(entity_id, kind, actor_id, detail) values (v_id, 'location_created', me, v_name || case when v_main then ' (رئيسي)' else ' (فرعي)' end);
      return jsonb_build_object('id', v_id, 'status', 'created');
    end if;
    select * into s from public.inventory_locations l where l.id = v_id and (br is null or coalesce(l.branch_id, home) = any(br)) for update;
    if not found then raise exception 'المخزن غير موجود'; end if;
    v_main := coalesce((p->>'main')::boolean, s.is_main); v_active := coalesce((p->>'active')::boolean, s.active);
    if (v_main <> s.is_main or v_active <> s.active) and not boss then raise exception 'نوع المخزن ووقفه للمدير العام وصاحب المركز'; end if;
    if s.kind = 'central' and not v_main then raise exception 'المخزن المركزي يبقى رئيسيًا'; end if;
    if s.active and not v_active then
      why := clinic_finance.store_busy(v_id); if why is not null then raise exception '%', why using hint = 'busy'; end if;
    end if;
    update public.inventory_locations set name = v_name, notes = v_notes, is_main = v_main, active = v_active where id = v_id;
    insert into public.inventory_audit_events(entity_id, kind, actor_id, detail)
      select v_id, e.kind, me, e.detail from (values ('location_renamed', s.name || ' → ' || v_name, s.name <> v_name), ('location_notes', v_notes, s.notes <> v_notes),
        ('location_kind', case when v_main then 'رئيسي' else 'فرعي' end, s.is_main <> v_main), (case when v_active then 'location_started' else 'location_stopped' end, v_name, s.active <> v_active)) e(kind, detail, changed) where e.changed;
    return jsonb_build_object('id', v_id, 'status', 'saved');
  end if;
  raise exception 'إجراء غير معروف';
exception when unique_violation then raise exception 'يوجد مخزن بنفس الاسم في هذا الفرع';
end $$;
revoke all on function public.inventory_stores(text, jsonb) from public, anon;
grant execute on function public.inventory_stores(text, jsonb) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

notify pgrst, 'reload schema';
commit;
