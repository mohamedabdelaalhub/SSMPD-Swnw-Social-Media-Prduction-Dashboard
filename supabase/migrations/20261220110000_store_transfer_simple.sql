-- 20261220110000 — simple store-to-store transfers. Owner decision 2026-12-20 (typed in the main chat, relayed by Main 10): «سهّل نقل المستلزمات
-- والأدوية من مخزن لمخزن… مبدأ البساطة» and, on the three rules, «موافق على التلاتة»:
--   (a) approvals — same branch → ONE approval, by the storekeeper of the SOURCE store; two different branches → the source storekeeper AND a
--       manager (two different people, as today). The central store (no branch) counts as the same branch as every store. Whoever requested the
--       transfer never approves it (maker ≠ checker); when the requester IS a storekeeper of the source, a manager gives the one approval instead.
--   (b) dispatch — automatic on the last required approval: the stock leaves the source at once, earliest expiry first (inventory_allocate_at);
--       not enough unexpired stock → the approval itself is refused (nothing half done).
--   (c) receive — no named receiver: any staff of the DESTINATION store with receive permission (receiver / senior nursing / storekeeper, and
--       the managers as today) confirms; the person who dispatched never receives. «✓ استلمت» = everything in one tap; «الكمية مختلفة» = a
--       quantity per line + a reason (the existing receive rules).
-- How (old bodies kept by rename, each still doing its own checks):
--   * inventory_transfers.receiver_id may be null (a new transfer names nobody; old transfers keep theirs);
--   * public.inventory_create_transfer      → inventory_create_transfer_before_simple (still used when a receiver is given);
--     p_receiver null = the new path: the destination's receive staff may also request («إلى» = my store);
--   * public.inventory_review_transfer      → inventory_review_transfer_before_simple, called first; then the rule (a) completion + (b) dispatch;
--   * public.inventory_receive_transfer     → inventory_receive_transfer_before_simple; the caller becomes the receiver when allowed (c);
--   * new: inventory_confirm_transfer (one tap / per line), inventory_transfer_stock (what «من» holds, FEFO lots, no cost),
--     inventory_transfers_list («النقلات»), inventory_transfer_dismiss (the source storekeeper's «تم استلام النقل» row);
--   * «للمراجعة النهاردة» (orange): wrapper by rename (old → clinic_finance.review_inbox_before_xfer): manager-lane rows that rule (a) no longer
--     needs are dropped; approval rows say when the approval dispatches and are blocked when the unexpired stock is short; destination staff get
--     «وصلك نقل من … — استلم»; the source storekeeper gets «تم استلام النقل» / «اتستلم بفرق» (14 days, until «تمام»). Receive staff who were not
--     in the inbox audience see it narrow (only these rows).
-- Rollback: supabase/rollbacks/20261220110000_store_transfer_simple.rollback.sql — Live dry-run: tests/store-transfer-simple-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.inventory_review_transfer_before_simple(uuid,text,boolean,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.inventory_review_transfer(uuid,text,boolean,text)') is null or to_regprocedure('public.inventory_receive_transfer(uuid,jsonb,text)') is null
     or to_regprocedure('public.inventory_create_transfer(uuid,uuid,uuid,jsonb,text)') is null then raise exception 'دوال التحويل بين المخازن غير موجودة'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null then raise exception 'طبّق «للمراجعة النهاردة» الأول'; end if;
end $$;
-- >>> body >>>
alter table public.inventory_transfers alter column receiver_id drop not null;

-- who already read «تم استلام النقل» (the source storekeeper's info row)
create table public.inventory_transfer_seen (
  transfer_id uuid not null references public.inventory_transfers(id) on delete cascade,
  admin_id uuid not null,
  seen_at timestamptz not null default now(),
  primary key (transfer_id, admin_id)
);
alter table public.inventory_transfer_seen enable row level security;
revoke all on table public.inventory_transfer_seen from public, anon, authenticated;

-- rule (a): does this transfer need a manager? (two different branches). The central store has no branch: it counts as the Sono branch
-- (owner 2026-12-20 «المخازن اللي موجودة دلوقتي كلها تتبع لفرع سونو») — the seeded «الفرع الحالي» row 00000000-0000-4000-8000-000000000002.
create function public.inventory_transfer_cross_branch(p_id uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(s.branch_id, '00000000-0000-4000-8000-000000000002'::uuid) <> coalesce(d.branch_id, '00000000-0000-4000-8000-000000000002'::uuid)
    from public.inventory_transfers t join public.inventory_locations s on s.id = t.source_id join public.inventory_locations d on d.id = t.destination_id
   where t.id = p_id
$$;
revoke all on function public.inventory_transfer_cross_branch(uuid) from public, anon, authenticated;

-- the requester is a storekeeper of the source → a manager gives the one approval (maker ≠ checker)
create function public.inventory_transfer_keeper_maker(p_id uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.inventory_transfers t join public.inventory_location_staff s on s.location_id = t.source_id and s.admin_id = t.requested_by
                  where t.id = p_id and s.responsibility = 'storekeeper')
$$;
revoke all on function public.inventory_transfer_keeper_maker(uuid) from public, anon, authenticated;

-- are the approvals complete under rule (a)?
create function public.inventory_transfer_approvals_done(p_id uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.inventory_transfer_cross_branch(t.id) then t.storekeeper_by is not null and t.manager_by is not null
              else t.storekeeper_by is not null or (t.manager_by is not null and public.inventory_transfer_keeper_maker(t.id)) end
    from public.inventory_transfers t where t.id = p_id
$$;
revoke all on function public.inventory_transfer_approvals_done(uuid) from public, anon, authenticated;

-- the lane this caller can still sign (null = none) — the same lanes inventory_review_transfer accepts, minus a manager lane rule (a) does not need
create function public.inventory_transfer_my_lane(p_id uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select case
           when t.status <> 'pending' then null
           when t.storekeeper_by is null and t.manager_by is distinct from public.my_admin_id() and public.inventory_location_can(t.source_id, 'storekeeper')
                and not (public.inventory_transfer_keeper_maker(t.id) and not public.inventory_transfer_cross_branch(t.id) and t.requested_by = public.my_admin_id()) then 'storekeeper'
           when t.manager_by is null and t.storekeeper_by is distinct from public.my_admin_id()
                and (public.inventory_location_can(t.source_id, 'manager') or public.inventory_location_can(t.destination_id, 'manager'))
                and (public.inventory_transfer_cross_branch(t.id) or public.inventory_transfer_keeper_maker(t.id) or t.storekeeper_by is not null) then 'manager' end
    from public.inventory_transfers t where t.id = p_id
$$;
revoke all on function public.inventory_transfer_my_lane(uuid) from public, anon, authenticated;

-- rule (b): the dispatch itself, FEFO from the source (the same steps as inventory_dispatch_transfer, without its two-signature check)
create function public.inventory_transfer_auto_dispatch(p_id uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare t public.inventory_transfers%rowtype; r record; a record;
begin
  select * into t from public.inventory_transfers where id = p_id for update;
  if not found or t.status <> 'approved' then raise exception 'التحويل غير جاهز للصرف'; end if;
  for r in select * from public.inventory_transfer_lines where transfer_id = p_id order by item_id loop
    for a in select * from public.inventory_allocate_at(t.source_id, r.item_id, r.quantity) loop
      insert into public.inventory_transfer_allocations(line_id, lot_id, quantity, unit_cost) values (r.id, a.lot_id, a.qty, a.unit_cost);
      insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, created_by)
        values (r.item_id, t.source_id, a.lot_id, 'transfer_out', -a.qty, a.unit_cost, 'transfer', p_id, public.my_admin_id());
    end loop;
  end loop;
  update public.inventory_transfers set status = 'in_transit', dispatched_by = public.my_admin_id(), dispatched_at = now() where id = p_id;
  insert into public.inventory_audit_events(entity_id, kind, actor_id, detail) values (p_id, 'transfer_dispatched', public.my_admin_id(), 'auto');
end $$;
revoke all on function public.inventory_transfer_auto_dispatch(uuid) from public, anon, authenticated;

-- create: a receiver given → the old path as it was; none → the new path (rule c)
alter function public.inventory_create_transfer(uuid, uuid, uuid, jsonb, text) rename to inventory_create_transfer_before_simple;
revoke all on function public.inventory_create_transfer_before_simple(uuid, uuid, uuid, jsonb, text) from public, anon, authenticated;
create function public.inventory_create_transfer(p_source uuid, p_destination uuid, p_receiver uuid, p_lines jsonb, p_note text default '')
returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
-- store_transfer_simple wrapper
declare v_id uuid; r jsonb; me uuid := public.my_admin_id(); v_qty numeric; v_item uuid;
begin
  if p_receiver is not null then return public.inventory_create_transfer_before_simple(p_source, p_destination, p_receiver, p_lines, p_note); end if;
  if me is null or not (public.inventory_location_can(p_source, 'request') or public.inventory_location_can(p_destination, 'request')
                        or public.inventory_location_can(p_destination, 'receive')) then
    raise exception 'طلب النقل لموظفي المخزن المستلم أو سينيور التمريض أو الإدارة'; end if;
  if p_source is null or p_destination is null or p_source = p_destination
     or (select count(*) from public.inventory_locations where id in (p_source, p_destination) and active) <> 2 then
    raise exception 'اختر مخزنين نشطين مختلفين («من» و«إلى»)'; end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) not between 1 and 500 then raise exception 'أضف الأصناف والكميات'; end if;
  if (select count(distinct x->>'item_id') from jsonb_array_elements(p_lines) x) <> jsonb_array_length(p_lines) then raise exception 'الصنف مكرر — اجمع كميته في سطر واحد'; end if;
  if length(coalesce(p_note, '')) > 500 then raise exception 'الملاحظة أطول من المسموح'; end if;
  insert into public.inventory_transfers(source_id, destination_id, requested_by, receiver_id, note) values (p_source, p_destination, me, null, coalesce(trim(p_note), ''))
    returning id into v_id;
  for r in select * from jsonb_array_elements(p_lines) loop
    begin v_qty := (r->>'quantity')::numeric; v_item := (r->>'item_id')::uuid; exception when others then raise exception 'كمية أو صنف غير صحيح'; end;
    if v_qty is null or v_qty <= 0 or v_qty <> round(v_qty, 3) then raise exception 'الكمية لازم تكون أكبر من صفر'; end if;
    if not exists (select 1 from public.inventory_items where id = v_item and active) then raise exception 'الصنف غير موجود أو موقوف'; end if;
    insert into public.inventory_transfer_lines(transfer_id, item_id, quantity) values (v_id, v_item, v_qty);
  end loop;
  insert into public.inventory_audit_events(entity_id, kind, actor_id) values (v_id, 'transfer_requested', me);
  return v_id;
end $$;
revoke all on function public.inventory_create_transfer(uuid, uuid, uuid, jsonb, text) from public, anon;
grant execute on function public.inventory_create_transfer(uuid, uuid, uuid, jsonb, text) to authenticated;

-- review: the old checks and signature first, then rule (a) completion and rule (b) dispatch
alter function public.inventory_review_transfer(uuid, text, boolean, text) rename to inventory_review_transfer_before_simple;
revoke all on function public.inventory_review_transfer_before_simple(uuid, text, boolean, text) from public, anon, authenticated;
create function public.inventory_review_transfer(p_id uuid, p_lane text, p_approve boolean, p_note text default '')
returns void language plpgsql security definer set search_path = pg_catalog, public as $$
-- store_transfer_simple wrapper
declare t public.inventory_transfers%rowtype; me uuid := public.my_admin_id();
begin
  select * into t from public.inventory_transfers where id = p_id for update;
  if found and t.status = 'pending' and p_approve then
    if t.requested_by = me then raise exception 'اللي طلب النقل ما يوافقش عليه — لازم شخص تاني'; end if;
  end if;
  perform public.inventory_review_transfer_before_simple(p_id, p_lane, p_approve, p_note);
  if coalesce(p_approve, false) then
    update public.inventory_transfers set status = 'approved' where id = p_id and status = 'pending' and public.inventory_transfer_approvals_done(p_id);
    if exists (select 1 from public.inventory_transfers where id = p_id and status = 'approved') then perform public.inventory_transfer_auto_dispatch(p_id); end if;
  end if;
end $$;
revoke all on function public.inventory_review_transfer(uuid, text, boolean, text) from public, anon;
grant execute on function public.inventory_review_transfer(uuid, text, boolean, text) to authenticated;

-- receive: any destination staff with receive permission becomes the receiver (rule c), never the one who dispatched; the old checks then run
alter function public.inventory_receive_transfer(uuid, jsonb, text) rename to inventory_receive_transfer_before_simple;
revoke all on function public.inventory_receive_transfer_before_simple(uuid, jsonb, text) from public, anon, authenticated;
create function public.inventory_receive_transfer(p_id uuid, p_lines jsonb, p_note text default '')
returns void language plpgsql security definer set search_path = pg_catalog, public as $$
-- store_transfer_simple wrapper
declare t public.inventory_transfers%rowtype; me uuid := public.my_admin_id();
begin
  select * into t from public.inventory_transfers where id = p_id for update;
  if found and t.status = 'in_transit' then
    if t.dispatched_by = me then raise exception 'اللي صرف النقل ما يستلموش — لازم حد من المخزن المستلم'; end if;
    if public.inventory_location_can(t.destination_id, 'receive') then update public.inventory_transfers set receiver_id = me where id = p_id; end if;
  end if;
  perform public.inventory_receive_transfer_before_simple(p_id, p_lines, p_note);
end $$;
revoke all on function public.inventory_receive_transfer(uuid, jsonb, text) from public, anon;
grant execute on function public.inventory_receive_transfer(uuid, jsonb, text) to authenticated;

-- «✓ استلمت» (p_lines null = everything) or «الكمية مختلفة» ([{line_id, quantity}], spread over the line's lots earliest expiry first)
create function public.inventory_confirm_transfer(p_id uuid, p_lines jsonb default null, p_note text default '')
returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb := '[]'::jsonb; l record; a record; q numeric; v_left numeric; take numeric;
begin
  if not exists (select 1 from public.inventory_transfers where id = p_id and status = 'in_transit') then raise exception 'النقل غير متاح للاستلام'; end if;
  if p_lines is not null then
    if jsonb_typeof(p_lines) <> 'array' or (select count(distinct x->>'line_id') from jsonb_array_elements(p_lines) x) <> jsonb_array_length(p_lines)
       or jsonb_array_length(p_lines) <> (select count(*) from public.inventory_transfer_lines where transfer_id = p_id) then
      raise exception 'اكتب الكمية اللي وصلت لكل صنف'; end if;
  end if;
  for l in select tl.id, tl.quantity from public.inventory_transfer_lines tl where tl.transfer_id = p_id order by tl.id loop
    if p_lines is null then q := null;
    else
      begin select (x->>'quantity')::numeric into q from jsonb_array_elements(p_lines) x where (x->>'line_id')::uuid = l.id;
      exception when others then raise exception 'كمية غير صحيحة'; end;
      if q is null or q < 0 or q > (select coalesce(sum(al.quantity), 0) from public.inventory_transfer_allocations al where al.line_id = l.id) then
        raise exception 'الكمية اللي وصلت لازم تكون بين صفر والكمية المبعوتة'; end if;
    end if;
    v_left := q;
    for a in select al.id, al.quantity from public.inventory_transfer_allocations al left join public.inventory_lots lt on lt.id = al.lot_id
              where al.line_id = l.id order by lt.expiry_date nulls last, al.id loop
      take := case when v_left is null then a.quantity else least(a.quantity, v_left) end;
      if v_left is not null then v_left := v_left - take; end if;
      v := v || jsonb_build_array(jsonb_build_object('allocation_id', a.id, 'quantity', take));
    end loop;
  end loop;
  perform public.inventory_receive_transfer(p_id, v, coalesce(p_note, ''));
end $$;
revoke all on function public.inventory_confirm_transfer(uuid, jsonb, text) from public, anon;
grant execute on function public.inventory_confirm_transfer(uuid, jsonb, text) to authenticated;

-- what «من» holds that may move: unexpired stock per item, its lots earliest expiry first (no cost)
create function public.inventory_transfer_stock(p_source uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v jsonb;
begin
  if me is null or not (public.inventory_location_can(p_source, 'view') or public.inventory_is_manager()
                        or exists (select 1 from public.inventory_location_staff s join public.inventory_locations l on l.id = s.location_id and l.active where s.admin_id = me)) then
    raise exception 'غير مسموح'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('item_id', i.id, 'name', i.name, 'sku', i.sku, 'unit', i.base_unit, 'kind', i.pricing_kind,
           'available', q.total, 'lots', q.lots) order by i.name), '[]'::jsonb)
    into v
    from (select b.item_id, sum(b.qty) total,
                 jsonb_agg(jsonb_build_object('lot_number', nullif(lt.lot_number, ''), 'expiry', lt.expiry_date, 'quantity', b.qty) order by lt.expiry_date nulls last, b.lot_id) lots
            from (select m.item_id, m.lot_id, sum(m.quantity_delta) qty from public.inventory_movements m left join public.inventory_lots x on x.id = m.lot_id
                   where m.location_id = p_source and (x.expiry_date is null or x.expiry_date >= current_date)
                   group by m.item_id, m.lot_id having sum(m.quantity_delta) > 0) b
            left join public.inventory_lots lt on lt.id = b.lot_id
           group by b.item_id) q
    join public.inventory_items i on i.id = q.item_id and i.active;
  return v;
end $$;
revoke all on function public.inventory_transfer_stock(uuid) from public, anon;
grant execute on function public.inventory_transfer_stock(uuid) to authenticated;

-- «النقلات»: the stores, and the transfers this caller may see (newest 200), with the step trail and what this caller may do
create function public.inventory_transfers_list(p_location uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v_stores jsonb; v_list jsonb;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'غير مسموح'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', concat_ws(' / ', b.name, l.name), 'branch_id', l.branch_id, 'rule_branch', coalesce(l.branch_id, '00000000-0000-4000-8000-000000000002'::uuid), 'central', l.branch_id is null,
           'mine', exists (select 1 from public.inventory_location_staff s where s.location_id = l.id and s.admin_id = me),
           'can_view', public.inventory_location_can(l.id, 'view'), 'can_receive', public.inventory_location_can(l.id, 'receive'),
           'can_request', public.inventory_location_can(l.id, 'request') or public.inventory_location_can(l.id, 'receive'))
           order by l.branch_id nulls first, b.name, l.name), '[]'::jsonb)
    into v_stores
    from public.inventory_locations l left join public.inventory_branches b on b.id = l.branch_id where l.active;
  select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'source_id', t.source_id, 'destination_id', t.destination_id,
           'from', (select concat_ws(' / ', b.name, lo.name) from public.inventory_locations lo left join public.inventory_branches b on b.id = lo.branch_id where lo.id = t.source_id),
           'to', (select concat_ws(' / ', b.name, lo.name) from public.inventory_locations lo left join public.inventory_branches b on b.id = lo.branch_id where lo.id = t.destination_id),
           'status', t.status, 'note', nullif(t.note, ''), 'created_at', t.created_at, 'by', (select a.name from public.admins a where a.id = t.requested_by),
           'mine', t.requested_by = me, 'cross_branch', public.inventory_transfer_cross_branch(t.id),
           'storekeeper_at', t.storekeeper_at, 'manager_at', t.manager_at, 'dispatched_at', t.dispatched_at, 'received_at', t.received_at,
           'received_by', (select a.name from public.admins a where a.id = t.received_by),
           'lane', public.inventory_transfer_my_lane(t.id),
           'can_receive', t.status = 'in_transit' and t.dispatched_by is distinct from me and public.inventory_location_can(t.destination_id, 'receive'),
           'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', tl.id, 'item_id', tl.item_id, 'name', i.name, 'unit', i.base_unit, 'kind', i.pricing_kind,
                        'quantity', tl.quantity, 'sent', (select sum(al.quantity) from public.inventory_transfer_allocations al where al.line_id = tl.id),
                        'received', (select sum(al.received_quantity) from public.inventory_transfer_allocations al where al.line_id = tl.id),
                        'lots', (select coalesce(jsonb_agg(jsonb_build_object('lot_number', nullif(lt.lot_number, ''), 'expiry', lt.expiry_date, 'quantity', al.quantity)
                                   order by lt.expiry_date nulls last, al.id), '[]'::jsonb)
                                   from public.inventory_transfer_allocations al left join public.inventory_lots lt on lt.id = al.lot_id where al.line_id = tl.id))
                        order by i.name), '[]'::jsonb)
                       from public.inventory_transfer_lines tl join public.inventory_items i on i.id = tl.item_id where tl.transfer_id = t.id))
           order by t.created_at desc), '[]'::jsonb)
    into v_list
    from (select * from public.inventory_transfers x
           where public.inventory_transfer_can_view(x.id) and (p_location is null or p_location in (x.source_id, x.destination_id))
           order by x.created_at desc limit 200) t;
  return jsonb_build_object('me', me, 'stores', v_stores, 'transfers', v_list);
end $$;
revoke all on function public.inventory_transfers_list(uuid) from public, anon;
grant execute on function public.inventory_transfers_list(uuid) to authenticated;

-- «تمام» on the source storekeeper's «تم استلام النقل» row
create function public.inventory_transfer_dismiss(p_id uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null or not exists (select 1 from public.inventory_transfers t join public.inventory_location_staff s on s.location_id = t.source_id and s.admin_id = me
                                where t.id = p_id and s.responsibility = 'storekeeper' and t.status in ('received', 'discrepancy')) then
    raise exception 'غير مسموح'; end if;
  insert into public.inventory_transfer_seen(transfer_id, admin_id) values (p_id, me) on conflict do nothing;
end $$;
revoke all on function public.inventory_transfer_dismiss(uuid) from public, anon;
grant execute on function public.inventory_transfer_dismiss(uuid) to authenticated;

-- the orange inbox
-- would signing this lane complete the approvals (and so dispatch at once)?
create function clinic_finance.xfer_final(p_id text, p_lane text) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(case when p_lane = 'storekeeper' then not public.inventory_transfer_cross_branch(t.id) or t.manager_by is not null
                       when p_lane = 'manager' then t.storekeeper_by is not null or (not public.inventory_transfer_cross_branch(t.id) and public.inventory_transfer_keeper_maker(t.id)) end, false)
    from public.inventory_transfers t where t.id = p_id::uuid
$$;
revoke all on function clinic_finance.xfer_final(text, text) from public, anon, authenticated;

-- the unexpired stock of «من» is short for a line → why the dispatching approval would be refused (never raises)
create function clinic_finance.xfer_short(p_id uuid) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare t text;
begin
  begin
    select case when exists (
             select 1 from public.inventory_transfers tr join public.inventory_transfer_lines l on l.transfer_id = tr.id
              where tr.id = p_id and l.quantity > (select coalesce(sum(greatest(q.s, 0)), 0) from (
                      select sum(m.quantity_delta) s from public.inventory_movements m left join public.inventory_lots lt on lt.id = m.lot_id
                       where m.location_id = tr.source_id and m.item_id = l.item_id and (lt.expiry_date is null or lt.expiry_date >= current_date)
                       group by m.lot_id) q))
           then 'الرصيد غير المنتهي في مخزن «من» لا يكفي للنقل — ارفضه أو استنى التوريد' end into t;
  exception when others then t := null; end;
  return t;
end $$;
revoke all on function clinic_finance.xfer_short(uuid) from public, anon, authenticated;

alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_xfer;
revoke all on function clinic_finance.review_inbox_before_xfer() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- store_transfer_simple wrapper
declare r jsonb := clinic_finance.review_inbox_before_xfer(); me uuid := public.my_admin_id(); sup boolean := false;
  keep jsonb; part jsonb := '[]'::jsonb; x jsonb; dropped int := 0; n int; staff boolean := false;
begin
  if me is null then return r; end if;
  begin execute 'select public.is_supervisor()' into sup; exception when others then sup := false; end;
  if coalesce(sup, false) then return r; end if;
  -- transfer approval rows: drop the manager lane rule (a) does not need; say when the approval dispatches; block when the stock is short
  begin
    if coalesce((r->>'visible')::boolean, false) and jsonb_typeof(r->'requests') = 'array' then
      select count(*) into dropped
        from jsonb_array_elements(r->'requests') e
       where e->>'source' = 'inv_transfer' and e->>'lane' = 'manager' and not coalesce((e->>'mine')::boolean, false)
         and public.inventory_transfer_my_lane((e->>'id')::uuid) is null;
      select coalesce(jsonb_agg(case when e->>'source' = 'inv_transfer' then
                 e || jsonb_build_object('final', clinic_finance.xfer_final(e->>'id', e->>'lane'), 'cross_branch', public.inventory_transfer_cross_branch((e->>'id')::uuid),
                                         'approve_blocked', coalesce(e->>'approve_blocked', case when clinic_finance.xfer_final(e->>'id', e->>'lane') then clinic_finance.xfer_short((e->>'id')::uuid) end))
               else e end order by o), '[]'::jsonb)
        into keep
        from jsonb_array_elements(r->'requests') with ordinality q(e, o)
       where not (e->>'source' = 'inv_transfer' and e->>'lane' = 'manager' and not coalesce((e->>'mine')::boolean, false)
                  and public.inventory_transfer_my_lane((e->>'id')::uuid) is null);
      r := jsonb_set(r, '{requests}', keep);
      if dropped > 0 then
        r := jsonb_set(r, '{counts,requests}', to_jsonb(greatest(0, coalesce((r#>>'{counts,requests}')::int, 0) - dropped)));
        r := jsonb_set(r, '{counts,total}', to_jsonb(greatest(0, coalesce((r#>>'{counts,total}')::int, 0) - dropped)));
      end if;
    end if;
  exception when others then null; end;
  -- «وصلك نقل من …»: in transit to a store where I am receive staff (not the one who dispatched)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'inv_transfer_receive', 'kind', 'receive', 'id', t.id,
             'from', (select concat_ws(' / ', b.name, lo.name) from public.inventory_locations lo left join public.inventory_branches b on b.id = lo.branch_id where lo.id = t.source_id),
             'to', (select concat_ws(' / ', b.name, lo.name) from public.inventory_locations lo left join public.inventory_branches b on b.id = lo.branch_id where lo.id = t.destination_id),
             'items', (select string_agg(i.name || ' × ' || trim(to_char(l.quantity, 'FM999999990.###')) || ' ' || i.base_unit, '، ' order by i.name)
                         from public.inventory_transfer_lines l join public.inventory_items i on i.id = l.item_id where l.transfer_id = t.id),
             'by', (select a.name from public.admins a where a.id = t.requested_by), 'at', t.dispatched_at, 'reason', nullif(t.note, ''),
             'amount', null, 'mine', false, 'approve_blocked', null, 'note_required', false,
             'rpc', 'inventory_confirm_transfer', 'action', 'receive') order by t.dispatched_at), '[]'::jsonb)
      into x
      from public.inventory_transfers t
     where t.status = 'in_transit' and t.dispatched_by is distinct from me
       and exists (select 1 from public.inventory_location_staff s join public.inventory_locations l on l.id = s.location_id and l.active
                    where s.location_id = t.destination_id and s.admin_id = me and s.responsibility in ('receiver', 'senior_nursing', 'storekeeper'))
       and public.inventory_location_can(t.destination_id, 'receive');
    part := part || x;
  exception when others then null; end;
  -- «تم استلام النقل» / «اتستلم بفرق» for the storekeeper of the source (14 days, until «تمام»)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'inv_transfer_done', 'kind', t.status, 'id', t.id, 'info', true,
             'from', (select concat_ws(' / ', b.name, lo.name) from public.inventory_locations lo left join public.inventory_branches b on b.id = lo.branch_id where lo.id = t.source_id),
             'to', (select concat_ws(' / ', b.name, lo.name) from public.inventory_locations lo left join public.inventory_branches b on b.id = lo.branch_id where lo.id = t.destination_id),
             'items', (select string_agg(i.name || ' × ' || trim(to_char(coalesce((select sum(al.received_quantity) from public.inventory_transfer_allocations al where al.line_id = l.id), 0), 'FM999999990.###'))
                                 || case when coalesce((select sum(al.received_quantity) from public.inventory_transfer_allocations al where al.line_id = l.id), 0)
                                              <> coalesce((select sum(al.quantity) from public.inventory_transfer_allocations al where al.line_id = l.id), 0)
                                         then ' من ' || trim(to_char((select sum(al.quantity) from public.inventory_transfer_allocations al where al.line_id = l.id), 'FM999999990.###')) else '' end
                                 || ' ' || i.base_unit, '، ' order by i.name)
                         from public.inventory_transfer_lines l join public.inventory_items i on i.id = l.item_id where l.transfer_id = t.id),
             'by', (select a.name from public.admins a where a.id = t.received_by), 'at', t.received_at,
             'reason', case when t.status = 'discrepancy' then (select nullif(ev.detail, '') from public.inventory_audit_events ev where ev.entity_id = t.id and ev.kind = 'transfer_received' order by ev.created_at desc limit 1) end,
             'amount', null, 'mine', false, 'approve_blocked', null, 'note_required', false, 'approve_only', true,
             'rpc', 'inventory_transfer_dismiss', 'action', 'seen') order by t.received_at), '[]'::jsonb)
      into x
      from public.inventory_transfers t
     where t.status in ('received', 'discrepancy') and t.received_at > now() - interval '14 days'
       and exists (select 1 from public.inventory_location_staff s where s.location_id = t.source_id and s.admin_id = me and s.responsibility = 'storekeeper')
       and not exists (select 1 from public.inventory_transfer_seen z where z.transfer_id = t.id and z.admin_id = me);
    part := part || x;
  exception when others then null; end;
  if not coalesce((r->>'visible')::boolean, false) then
    select exists (select 1 from public.inventory_location_staff s join public.inventory_locations l on l.id = s.location_id and l.active
                    where s.admin_id = me and s.responsibility in ('receiver', 'senior_nursing', 'storekeeper')) into staff;
    if jsonb_array_length(part) = 0 and not staff then return r; end if;
    r := jsonb_build_object('visible', true, 'narrow', true, 'can_review', false, 'requests', '[]'::jsonb, 'shifts', '[]'::jsonb, 'handovers', '[]'::jsonb,
                            'open_shifts', '[]'::jsonb, 'counts', jsonb_build_object('requests', 0, 'total', 0));
  end if;
  if jsonb_array_length(part) = 0 then return r; end if;
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
  n := jsonb_array_length(part);
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
