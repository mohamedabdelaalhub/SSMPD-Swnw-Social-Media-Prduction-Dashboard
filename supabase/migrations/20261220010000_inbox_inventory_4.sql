-- 20261220010000 — «للمراجعة النهاردة» (orange button), batch 4 (inventory). Owner standing rule 2026-12-19 (typed in the main chat, relayed by
-- Main 10): «الاورنج انا عايز اي طلب يتعمل يوصل للي المفروض يعتمده في الزرار الاورنج». Five inventory requests that wait for an approver are added
-- to the «requests» group, each decided by its EXISTING RPC (no new write path), visible only to the people that RPC lets decide:
--   inv_supply   — inventory_requests staff_supply, pending → inventory_supply_process(id, 'dispatch'|'reject', note);
--                  inventory_supply_can_manage(store) (super / GM / the store's storekeeper or manager)
--   inv_request  — inventory_requests purchase / issue, pending → inventory_review_request(id, approve, note); inventory_can_manage()
--                  (super / GM / FM / accountant)
--   inv_transfer — inventory_transfers pending, two lanes by two different people → inventory_review_transfer(id, lane, approve, note); the row
--                  carries the lane this caller can still sign (storekeeper of the source store, or manager of either store)
--   inv_count    — inventory_count_sessions submitted → inventory_approve_count(id) (approve only — the RPC has no reject);
--                  inventory_location_can(store, 'manager')
--   inv_import   — inventory_import_batches pending (opening balance / count from Excel) → inventory_approve_import(id, approve);
--                  inventory_location_can(store, 'manager')
-- mine = the maker → no buttons, not counted (the inventory screens keep their own rules). approve_blocked = the RPC would refuse approval (period
-- closed, not enough unexpired stock, a count / import that would fail its own checks) → only «رفض» (count: the reason only).
-- Money is shown only to those who may see costs (clinic_reception.can_see_cost() or the store's manager), as the inventory screens do.
-- Same audience as the rest of the inbox (the base gate is unchanged). Each part sits in its own begin … exception block. Wrapper by rename
-- (old body → clinic_finance.review_inbox_before_inv4, still called first) + read-only helpers. Read-only; no data touched.
-- Rollback: supabase/rollbacks/20261220010000_inbox_inventory_4.rollback.sql — Live dry-run: tests/inbox-inventory-4-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_inv4()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null then raise exception 'طبّق «للمراجعة النهاردة» الأول'; end if;
end $$;
-- >>> body >>>
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_inv4;
revoke all on function clinic_finance.review_inbox_before_inv4() from public, anon, authenticated;

-- unexpired stock of one item in one store (what inventory_allocate_at may hand out)
create function clinic_finance.inbox4_fresh_stock(p_location uuid, p_item uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(greatest(q.s, 0)), 0) from (
    select sum(m.quantity_delta) s from public.inventory_movements m left join public.inventory_lots lt on lt.id = m.lot_id
     where m.location_id = p_location and m.item_id = p_item and (lt.expiry_date is null or lt.expiry_date >= current_date)
     group by m.lot_id) q
$$;
revoke all on function clinic_finance.inbox4_fresh_stock(uuid, uuid) from public, anon, authenticated;

-- why approving would be refused, never raising
create function clinic_finance.inbox4_block(p_source text, p_id uuid) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare t text; locked boolean;
begin
  begin
    locked := exists (select 1 from clinic_finance.periods where closed_through >= (now() at time zone 'Africa/Cairo')::date);
    if p_source = 'inv_supply' then
      select case when locked then 'الفترة المالية مقفلة — الصرف غير متاح'
                  when length(r.note) > 448 then 'ملاحظة الطلب أطول من المسموح للصرف — ارفضه واطلب طلبًا جديدًا'
                  when exists (select 1 from public.inventory_request_lines l join public.inventory_items i on i.id = l.item_id
                                where l.request_id = r.id and (not i.active or clinic_finance.inbox4_fresh_stock(r.supply_location_id, l.item_id) < l.quantity))
                    then 'الرصيد غير المنتهي في المخزن لا يكفي للصرف' end
        into t from public.inventory_requests r where r.id = p_id;
    elsif p_source = 'inv_request' then
      t := case when locked then 'الفترة المالية مقفلة' end;
    elsif p_source = 'inv_count' then
      select case when exists (select 1 from public.inventory_count_lines l where l.session_id = s.id and (l.counted_quantity is null
                    or public.inventory_location_balance(s.location_id, l.item_id, l.lot_id, false) + (l.counted_quantity - l.system_quantity) < 0))
                  then 'الجرد غير مكتمل أو فروقه مع الحركات اللاحقة ستسبب رصيدًا سالبًا — راجعه من شاشة المخزن' end
        into t from public.inventory_count_sessions s where s.id = p_id;
    elsif p_source = 'inv_import' then
      select case
          when exists (select 1 from jsonb_array_elements(b.payload) e where coalesce((e->>'quantity')::numeric * (e->>'factor')::numeric, 0) > 0
                         and (nullif(e->>'unit_cost', '') is null or (e->>'unit_cost')::numeric < 0))
            then 'استكمل تكلفة الوحدة قبل الاعتماد'
          when exists (select 1 from jsonb_array_elements(b.payload) e where nullif(e->>'item_id', '') is null
                         and exists (select 1 from public.inventory_items i where lower(trim(i.name)) = lower(trim(e->>'name'))))
            then 'يوجد صنف بالاسم نفسه — ارجع للمطابقة من شاشة المخزن'
          when exists (select 1 from jsonb_array_elements(b.payload) e join public.inventory_items i on i.id = nullif(e->>'item_id', '')::uuid
                         where not i.active or i.base_unit <> trim(e->>'unit'))
            then 'وحدة الصرف لا تطابق الصنف أو الصنف موقوف' end
        into t from public.inventory_import_batches b where b.id = p_id;
    end if;
  exception when others then t := null; end;
  return t;
end $$;
revoke all on function clinic_finance.inbox4_block(text, uuid) from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_inventory_4 wrapper
declare r jsonb := clinic_finance.review_inbox_before_inv4(); me uuid := public.my_admin_id();
  sup boolean := false; ok boolean; cost boolean := false; part jsonb := '[]'::jsonb; x jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin execute 'select public.is_supervisor()' into sup; exception when others then sup := false; end;
  if coalesce(sup, false) then return r; end if;
  begin execute 'select clinic_reception.can_see_cost()' into cost; exception when others then cost := false; end;
  cost := coalesce(cost, false);
  -- staff supply requests
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'inv_supply', 'kind', 'supply', 'id', q.id,
             'amount', case when cost or public.inventory_location_can(q.supply_location_id, 'manage') then
               (select round(sum(l.quantity * public.inventory_location_cost(q.supply_location_id, l.item_id)), 2) from public.inventory_request_lines l where l.request_id = q.id) end,
             'store', (select concat_ws(' / ', b.name, lo.name) from public.inventory_locations lo left join public.inventory_branches b on b.id = lo.branch_id where lo.id = q.supply_location_id),
             'items', (select string_agg(i.name || ' × ' || trim(to_char(l.quantity, 'FM999999990.###')) || ' ' || i.base_unit, '، ' order by i.name)
                         from public.inventory_request_lines l join public.inventory_items i on i.id = l.item_id where l.request_id = q.id),
             'by', (select a.name from public.admins a where a.id = q.requester_id), 'at', q.requested_at, 'reason', nullif(q.note, ''),
             'mine', q.requester_id = me, 'approve_blocked', clinic_finance.inbox4_block('inv_supply', q.id),
             'note_required', true, 'rpc', 'inventory_supply_process', 'action', 'dispatch') order by q.requested_at), '[]'::jsonb)
      into x
      from public.inventory_requests q
     where q.staff_supply and q.status = 'pending' and public.inventory_supply_can_manage(q.supply_location_id);
    part := part || x;
  exception when others then null; end;
  -- purchase / issue requests of the central store
  begin
    ok := false; execute 'select public.inventory_can_manage()' into ok;
    if coalesce(ok, false) then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'inv_request', 'kind', q.request_type, 'id', q.id,
               'amount', case when cost then (select round(sum(l.quantity * coalesce(l.requested_unit_cost, l.package_cost / nullif(i.units_per_pack, 0), 0)), 2)
                                               from public.inventory_request_lines l join public.inventory_items i on i.id = l.item_id where l.request_id = q.id) end,
               'supplier', nullif(q.supplier_name, ''),
               'items', (select string_agg(i.name || ' × ' || trim(to_char(l.quantity, 'FM999999990.###')) || ' ' || i.base_unit, '، ' order by i.name)
                           from public.inventory_request_lines l join public.inventory_items i on i.id = l.item_id where l.request_id = q.id),
               'by', (select a.name from public.admins a where a.id = q.requester_id), 'at', q.requested_at, 'reason', nullif(q.note, ''),
               'mine', q.requester_id = me, 'approve_blocked', clinic_finance.inbox4_block('inv_request', q.id),
               'note_required', true, 'rpc', 'inventory_review_request', 'action', 'review') order by q.requested_at), '[]'::jsonb)
        into x
        from public.inventory_requests q
       where not q.staff_supply and q.status = 'pending';
      part := part || x;
    end if;
  exception when others then null; end;
  -- store-to-store transfers (one row per transfer, with the lane this caller can still sign)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'inv_transfer', 'kind', t.lane, 'lane', t.lane, 'id', t.id,
             'amount', case when cost or public.inventory_location_can(t.source_id, 'manage') then
               (select round(sum(l.quantity * public.inventory_location_cost(t.source_id, l.item_id)), 2) from public.inventory_transfer_lines l where l.transfer_id = t.id) end,
             'from', (select concat_ws(' / ', b.name, lo.name) from public.inventory_locations lo left join public.inventory_branches b on b.id = lo.branch_id where lo.id = t.source_id),
             'to', (select concat_ws(' / ', b.name, lo.name) from public.inventory_locations lo left join public.inventory_branches b on b.id = lo.branch_id where lo.id = t.destination_id),
             'items', (select string_agg(i.name || ' × ' || trim(to_char(l.quantity, 'FM999999990.###')) || ' ' || i.base_unit, '، ' order by i.name)
                         from public.inventory_transfer_lines l join public.inventory_items i on i.id = l.item_id where l.transfer_id = t.id),
             'other_signed', t.other_signed,
             'by', (select a.name from public.admins a where a.id = t.requested_by), 'at', t.created_at, 'reason', nullif(t.note, ''),
             'mine', t.requested_by = me, 'approve_blocked', null,
             'note_required', true, 'rpc', 'inventory_review_transfer', 'action', t.lane) order by t.created_at), '[]'::jsonb)
      into x
      from (select tr.*, case
                     when tr.storekeeper_by is null and tr.manager_by is distinct from me and public.inventory_location_can(tr.source_id, 'storekeeper') then 'storekeeper'
                     when tr.manager_by is null and tr.storekeeper_by is distinct from me
                          and (public.inventory_location_can(tr.source_id, 'manager') or public.inventory_location_can(tr.destination_id, 'manager')) then 'manager' end lane,
                   (tr.storekeeper_by is not null or tr.manager_by is not null) other_signed
              from public.inventory_transfers tr where tr.status = 'pending') t
     where t.lane is not null;
    part := part || x;
  exception when others then null; end;
  -- submitted stock counts (approve only)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'inv_count', 'kind', 'count', 'id', s.id,
             'amount', case when cost or public.inventory_location_can(s.location_id, 'manage') then
               (select round(sum(abs(coalesce(l.counted_quantity, l.system_quantity) - l.system_quantity) * public.inventory_location_cost(s.location_id, l.item_id, l.lot_id, false)), 2)
                  from public.inventory_count_lines l where l.session_id = s.id) end,
             'name', s.title,
             'store', (select concat_ws(' / ', b.name, lo.name) from public.inventory_locations lo left join public.inventory_branches b on b.id = lo.branch_id where lo.id = s.location_id),
             'lines', (select count(*) from public.inventory_count_lines l where l.session_id = s.id),
             'diffs', (select count(*) from public.inventory_count_lines l where l.session_id = s.id and l.counted_quantity is distinct from l.system_quantity),
             'by', (select a.name from public.admins a where a.id = s.assigned_to), 'at', coalesce(s.submitted_at, s.created_at), 'reason', nullif(s.note, ''),
             'mine', s.assigned_to = me, 'approve_blocked', clinic_finance.inbox4_block('inv_count', s.id),
             'note_required', false, 'approve_only', true, 'rpc', 'inventory_approve_count', 'action', 'approve') order by s.submitted_at), '[]'::jsonb)
      into x
      from public.inventory_count_sessions s
     where s.status = 'submitted' and public.inventory_location_can(s.location_id, 'manager');
    part := part || x;
  exception when others then null; end;
  -- imported opening balances / counts
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'inv_import', 'kind', b.mode, 'id', b.id,
             'amount', case when cost or public.inventory_location_can(b.location_id, 'manage') then
               (select round(sum(coalesce((e->>'quantity')::numeric * (e->>'factor')::numeric * nullif(e->>'unit_cost', '')::numeric, 0)), 2) from jsonb_array_elements(b.payload) e) end,
             'store', (select concat_ws(' / ', br.name, lo.name) from public.inventory_locations lo left join public.inventory_branches br on br.id = lo.branch_id where lo.id = b.location_id),
             'file', nullif(b.filename, ''), 'as_of', b.as_of, 'rows', jsonb_array_length(b.payload),
             'by', (select a.name from public.admins a where a.id = b.created_by), 'at', b.created_at, 'reason', null,
             'mine', b.created_by = me, 'approve_blocked', clinic_finance.inbox4_block('inv_import', b.id),
             'note_required', false, 'rpc', 'inventory_approve_import', 'action', 'approve') order by b.created_at), '[]'::jsonb)
      into x
      from public.inventory_import_batches b
     where b.status = 'pending' and public.inventory_location_can(b.location_id, 'manager');
    part := part || x;
  exception when others then null; end;
  if jsonb_array_length(part) = 0 then return r; end if;
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
  select count(*) into n from jsonb_array_elements(part) e where not coalesce((e->>'mine')::boolean, false);
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< body <<<
commit;
