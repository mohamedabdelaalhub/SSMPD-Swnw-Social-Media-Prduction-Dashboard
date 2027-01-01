-- Live dry-run of 20261220110000_store_transfer_simple (simple store-to-store transfers, owner «موافق على التلاتة») — ONE transaction ending in
-- ROLLBACK: nothing kept. THROWAWAY actors, branches, stores, items, lots and stock (rolled back; every transfer action runs inside a block that is
-- undone before the rollback block): su super_admin · ka storekeeper of A1 · kb storekeeper of A1 and A2 · ra receiver of A2 · na senior nursing
-- of A2 · rb receiver of B1 · mb manager of B1 · pu page_manager with no store (refused). A1, A2 in branch A; B1 in branch B.
-- 00 body applied · 01 ra (receive staff of «إلى») requests A1→A2 with no named receiver; pu refused · 02 same branch: ka's inbox row is the
-- storekeeper lane and final, su gets no manager row, ra (maker) cannot approve · 03 ka approves → dispatched at once, earliest expiry first ·
-- 04 «وصلك نقل» for ra and na, not for ka / pu · 05 na (not the requester) receives in one tap → received, stock in A2 · 06 ka's «تم استلام
-- النقل» row, «تمام» removes it · 07 A1→B1 (two branches): ka approves → still waiting, mb approves → dispatched · 08 «الكمية مختلفة» needs a
-- reason; with one → discrepancy + ka's «اتستلم بفرق» row with the reason · 09 kb (storekeeper of A1) requests A1→A2: su approves as manager →
-- dispatched · 10 stock short → the inbox row is blocked and the approval refused, nothing signed · 11 a named receiver still takes the old path ·
-- 12 «النقلات» list and «من» stock (FEFO lots, expired lot left out, no cost); pu refused · 13 ra (not in the old audience) sees the inbox narrow;
-- pu does not · 12b the central store counts as the Sono branch (owner 2026-12-20) · 14 the rollback block (verbatim) restores everything
-- exactly (grants in the live order; on failure it names what differs). No names printed.
begin;
set local statement_timeout = '90s';
create temp table st_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table st_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare u uuid; a uuid; k text;
begin
  foreach k in array array['su', 'ka', 'kb', 'ra', 'na', 'rb', 'mb', 'pu'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (u, 'authenticated', 'authenticated', 'st-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (u, 'st-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', 'تجربة (rollback) ' || k,
              case k when 'su' then 'super_admin' else 'page_manager' end, true) returning id into a;
    insert into st_ctx values (k, u), (k || '_a', a);
  end loop;
  insert into st_ctx values ('inbox_md5', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure))),
    ('fn_md5', (select md5(string_agg(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, ''), '|' order by p.proname))
                  from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('inventory_create_transfer', 'inventory_review_transfer', 'inventory_receive_transfer'))),
    ('notnull', (select attnotnull::text from pg_attribute where attrelid = 'public.inventory_transfers'::regclass and attname = 'receiver_id'));
end $pre$;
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
create function pg_temp.st_as(k text, q text) returns jsonb language plpgsql as $f$
declare u text := (select vv from st_ctx where kk = k); v jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin execute q into v; exception when others then v := jsonb_build_object('error', left(sqlerrm, 200)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
create function pg_temp.st_id(t text) returns uuid language sql immutable as $f$ select case when t ~ '^[0-9a-f-]{36}$' then t::uuid end $f$;
create function pg_temp.st_c(k text) returns text language sql as $f$ select vv from st_ctx where kk = k $f$;
create function pg_temp.st_row(k text, src text, id text) returns jsonb language sql as $f$
  select pg_temp.st_as(k, format($q$select coalesce((select e from jsonb_array_elements(coalesce(public.clinic_review_inbox()->'requests', '[]')) e where e->>'source' = %L and e->>'id' = %L limit 1), 'null'::jsonb)$q$, src, id))
$f$;
create function pg_temp.st_new(k text, src text, dst text, lines jsonb, rcv text default null) returns text language plpgsql as $f$
declare v jsonb;
begin
  v := pg_temp.st_as(k, format($q$select to_jsonb(public.inventory_create_transfer(%L::uuid, %L::uuid, %L::uuid, %L::jsonb, 'تجربة نقل (rollback)'))$q$, pg_temp.st_c(src), pg_temp.st_c(dst), rcv, lines::text));
  if v ? 'error' then return 'ERR ' || (v->>'error'); end if;
  return v #>> '{}';
end $f$;
create function pg_temp.st_review(k text, id text, lane text, ok boolean, note text default 'موافق') returns jsonb language sql as $f$
  select pg_temp.st_as(k, format($q$select to_jsonb(public.inventory_review_transfer(%L::uuid, %L, %L::boolean, %L)::text)$q$, id, lane, ok, note))
$f$;
create function pg_temp.st_confirm(k text, id text, lines jsonb default null, note text default '') returns jsonb language sql as $f$
  select pg_temp.st_as(k, format($q$select to_jsonb(public.inventory_confirm_transfer(%L::uuid, %L::jsonb, %L)::text)$q$, id, lines::text, note))
$f$;
create function pg_temp.st_bal(loc text, item text) returns numeric language sql as $f$
  select coalesce(sum(quantity_delta), 0) from public.inventory_movements where location_id = pg_temp.st_c(loc)::uuid and item_id = pg_temp.st_c(item)::uuid
$f$;
create function pg_temp.st_notice() returns trigger language plpgsql as $f$ begin raise notice '% | % | %', new.chk, new.ok, new.detail; return new; end $f$;
create trigger st_res_notice after insert on st_res for each row execute function pg_temp.st_notice();
do $t$
declare acc jsonb := '[]'::jsonb; ba uuid; bb uuid; a1 uuid; a2 uuid; b1 uuid; i1 uuid; i2 uuid; l0 uuid; l1 uuid; l2 uuid; ln uuid; su uuid := pg_temp.st_c('su_a')::uuid;
  t1 text; t2 text; t3 text; t4 text; t5 text; x text; v jsonb; v2 jsonb; v3 jsonb; v4 jsonb; tr public.inventory_transfers%rowtype; s text;
begin
  acc := acc || jsonb_build_array(jsonb_build_array('00 body applied', to_regprocedure('public.inventory_review_transfer_before_simple(uuid,text,boolean,text)') is not null
    and to_regprocedure('public.inventory_confirm_transfer(uuid,jsonb,text)') is not null and to_regclass('public.inventory_transfer_seen') is not null, ''));
  begin
    insert into public.inventory_branches(name) values ('تجربة فرع أ ' || left(gen_random_uuid()::text, 6)) returning id into ba;
    insert into public.inventory_branches(name) values ('تجربة فرع ب ' || left(gen_random_uuid()::text, 6)) returning id into bb;
    insert into public.inventory_locations(branch_id, name, kind) values (ba, 'تجربة مخزن أ1', 'substore') returning id into a1;
    insert into public.inventory_locations(branch_id, name, kind) values (ba, 'تجربة مخزن أ2', 'substore') returning id into a2;
    insert into public.inventory_locations(branch_id, name, kind) values (bb, 'تجربة مخزن ب1', 'substore') returning id into b1;
    insert into st_ctx values ('a1', a1), ('a2', a2), ('b1', b1);
    insert into public.inventory_location_staff(location_id, admin_id, responsibility) values
      (a1, pg_temp.st_c('ka_a')::uuid, 'storekeeper'), (a1, pg_temp.st_c('kb_a')::uuid, 'storekeeper'), (a2, pg_temp.st_c('kb_a')::uuid, 'storekeeper'),
      (a2, pg_temp.st_c('ra_a')::uuid, 'receiver'), (a2, pg_temp.st_c('na_a')::uuid, 'senior_nursing'), (b1, pg_temp.st_c('rb_a')::uuid, 'receiver'),
      (b1, pg_temp.st_c('mb_a')::uuid, 'manager');
    insert into public.inventory_items(name, base_unit, pricing_kind, created_by) values ('تجربة جوانتي (rollback)', 'قطعة', 'supply', su) returning id into i1;
    insert into public.inventory_items(name, base_unit, pricing_kind, created_by) values ('تجربة محلول (rollback)', 'كيس', 'medicine', su) returning id into i2;
    insert into st_ctx values ('i1', i1), ('i2', i2);
    insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, created_by) values (i2, 'T-L0', current_date - 1, 5, 3, su) returning id into l0;
    insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, created_by) values (i2, 'T-L1', current_date + 100, 12, 3, su) returning id into l1;
    insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, created_by) values (i2, 'T-L2', current_date + 200, 8, 3, su) returning id into l2;
    insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, created_by, note) values
      (i1, a1, null, 'opening_balance', 50, 2, su, 'تجربة (rollback)'), (i2, a1, l0, 'opening_balance', 5, 3, su, 'تجربة (rollback)'),
      (i2, a1, l1, 'opening_balance', 12, 3, su, 'تجربة (rollback)'), (i2, a1, l2, 'opening_balance', 8, 3, su, 'تجربة (rollback)');

    -- 01 request with no named receiver
    t1 := pg_temp.st_new('ra', 'a1', 'a2', jsonb_build_array(jsonb_build_object('item_id', i1, 'quantity', 10), jsonb_build_object('item_id', i2, 'quantity', 15)));
    x := pg_temp.st_new('pu', 'a1', 'a2', jsonb_build_array(jsonb_build_object('item_id', i1, 'quantity', 1)));
    select * into tr from public.inventory_transfers where id = pg_temp.st_id(t1);
    acc := acc || jsonb_build_array(jsonb_build_array('01 receive staff of «إلى» request with no named receiver; no-store user refused',
      t1 not like 'ERR%' and tr.receiver_id is null and tr.status = 'pending' and x like 'ERR%', left(t1, 120) || ' | ' || left(x, 120)));
    -- 02 same branch: one lane
    v := pg_temp.st_row('ka', 'inv_transfer', t1); v2 := pg_temp.st_row('su', 'inv_transfer', t1); v3 := pg_temp.st_review('ra', t1, 'storekeeper', true);
    acc := acc || jsonb_build_array(jsonb_build_array('02 same branch: storekeeper lane and final for ka, no manager row for su, the maker refused',
      v->>'lane' = 'storekeeper' and (v->>'final')::boolean and v->>'approve_blocked' is null and not (v->>'mine')::boolean
      and v2 = 'null'::jsonb and v3->>'error' like '%اللي طلب النقل%', left(coalesce(v::text, ''), 160) || ' | ' || left(coalesce(v2::text, ''), 80) || ' | ' || coalesce(v3->>'error', v3::text)));
    -- 03 ka approves → dispatched now, FEFO
    v := pg_temp.st_review('ka', t1, 'storekeeper', true);
    select * into tr from public.inventory_transfers where id = pg_temp.st_id(t1);
    select string_agg(lt.lot_number || ':' || al.quantity::float8::text, ',' order by lt.expiry_date) into s
      from public.inventory_transfer_allocations al join public.inventory_transfer_lines l on l.id = al.line_id join public.inventory_lots lt on lt.id = al.lot_id
     where l.transfer_id = pg_temp.st_id(t1) and l.item_id = i2;
    acc := acc || jsonb_build_array(jsonb_build_array('03 one approval dispatches at once, earliest expiry first, expired lot left',
      not (v ? 'error') and tr.status = 'in_transit' and tr.dispatched_by::text = pg_temp.st_c('ka_a') and tr.storekeeper_by::text = pg_temp.st_c('ka_a') and tr.manager_by is null
      and s = 'T-L1:12,T-L2:3' and pg_temp.st_bal('a1', 'i1') = 40 and pg_temp.st_bal('a1', 'i2') = 10, coalesce(v->>'error', '') || ' ' || coalesce(s, '') || ' ' || tr.status));
    -- 04 «وصلك نقل»
    v := pg_temp.st_row('ra', 'inv_transfer_receive', t1); v2 := pg_temp.st_row('na', 'inv_transfer_receive', t1);
    v3 := pg_temp.st_row('ka', 'inv_transfer_receive', t1); v4 := pg_temp.st_row('pu', 'inv_transfer_receive', t1);
    acc := acc || jsonb_build_array(jsonb_build_array('04 «وصلك نقل» for the destination staff only',
      v->>'rpc' = 'inventory_confirm_transfer' and v2->>'id' = t1 and v3 = 'null'::jsonb and v4 = 'null'::jsonb and v->>'items' like '%×%',
      left(coalesce(v::text, ''), 160) || ' | ' || left(coalesce(v3::text, ''), 60) || ' | ' || left(coalesce(v4::text, ''), 60)));
    -- 05 one-tap receive by na
    v2 := pg_temp.st_confirm('ka', t1); v := pg_temp.st_confirm('na', t1);
    select * into tr from public.inventory_transfers where id = pg_temp.st_id(t1);
    acc := acc || jsonb_build_array(jsonb_build_array('05 the dispatcher cannot receive; na receives everything in one tap',
      v2->>'error' like '%اللي صرف%' and not (v ? 'error') and tr.status = 'received' and tr.receiver_id::text = pg_temp.st_c('na_a') and tr.received_by::text = pg_temp.st_c('na_a')
      and pg_temp.st_bal('a2', 'i1') = 10 and pg_temp.st_bal('a2', 'i2') = 15, coalesce(v2->>'error', v2::text) || ' | ' || coalesce(v->>'error', '') || ' ' || tr.status));
    -- 06 «تم استلام النقل» for ka, «تمام»
    v := pg_temp.st_row('ka', 'inv_transfer_done', t1);
    v4 := pg_temp.st_as('pu', format('select to_jsonb(public.inventory_transfer_dismiss(%L::uuid)::text)', t1));
    v2 := pg_temp.st_as('ka', format('select to_jsonb(public.inventory_transfer_dismiss(%L::uuid)::text)', t1));
    v3 := pg_temp.st_row('ka', 'inv_transfer_done', t1);
    acc := acc || jsonb_build_array(jsonb_build_array('06 «تم استلام النقل» for the source storekeeper, «تمام» removes it (others refused)',
      v->>'kind' = 'received' and v->>'rpc' = 'inventory_transfer_dismiss' and v4 ? 'error' and not (v2 ? 'error') and v3 = 'null'::jsonb,
      left(coalesce(v::text, ''), 140) || ' | ' || coalesce(v2->>'error', '') || ' | ' || left(coalesce(v3::text, ''), 60)));
    -- 07 two branches: two approvals
    t2 := pg_temp.st_new('rb', 'a1', 'b1', jsonb_build_array(jsonb_build_object('item_id', i1, 'quantity', 5)));
    v := pg_temp.st_review('ka', t2, 'storekeeper', true);
    select * into tr from public.inventory_transfers where id = pg_temp.st_id(t2);
    v2 := pg_temp.st_row('mb', 'inv_transfer', t2); v4 := pg_temp.st_row('su', 'inv_transfer', t2);
    v3 := pg_temp.st_review('mb', t2, 'manager', true);
    s := (select status from public.inventory_transfers where id = tr.id);
    acc := acc || jsonb_build_array(jsonb_build_array('07 two branches: storekeeper approval waits, the manager''s approval dispatches',
      t2 not like 'ERR%' and not (v ? 'error') and tr.status = 'pending' and tr.storekeeper_by is not null and v2->>'lane' = 'manager' and (v2->>'final')::boolean
      and (v2->>'cross_branch')::boolean and v4->>'lane' = 'manager' and not (v3 ? 'error') and s = 'in_transit' and pg_temp.st_bal('a1', 'i1') = 35,
      left(t2, 80) || ' ' || coalesce(v->>'error', '') || ' ' || coalesce(tr.status, '') || ' ' || left(coalesce(v2::text, ''), 100) || ' ' || coalesce(v3->>'error', '') || ' ' || coalesce(s, '')));
    -- 08 «الكمية مختلفة»
    select id into ln from public.inventory_transfer_lines where transfer_id = pg_temp.st_id(t2);
    v := pg_temp.st_confirm('rb', t2, jsonb_build_array(jsonb_build_object('line_id', ln, 'quantity', 3)), '');
    v2 := pg_temp.st_confirm('rb', t2, jsonb_build_array(jsonb_build_object('line_id', ln, 'quantity', 3)), 'وصل 3 بس — كرتونة ناقصة');
    v3 := pg_temp.st_row('ka', 'inv_transfer_done', t2);
    acc := acc || jsonb_build_array(jsonb_build_array('08 a different quantity needs a reason; with one → discrepancy, the source storekeeper is told',
      v->>'error' like '%ملاحظة%' and not (v2 ? 'error') and (select status from public.inventory_transfers where id = pg_temp.st_id(t2)) = 'discrepancy' and pg_temp.st_bal('b1', 'i1') = 3
      and v3->>'kind' = 'discrepancy' and v3->>'reason' like '%كرتونة%' and v3->>'items' like '%3 من 5%',
      coalesce(v->>'error', v::text) || ' | ' || coalesce(v2->>'error', '') || ' | ' || left(coalesce(v3::text, ''), 160)));
    -- 09 the requester is a storekeeper of the source → a manager gives the one approval
    t3 := pg_temp.st_new('kb', 'a1', 'a2', jsonb_build_array(jsonb_build_object('item_id', i1, 'quantity', 2)));
    v := pg_temp.st_row('su', 'inv_transfer', t3); v2 := pg_temp.st_review('kb', t3, 'storekeeper', true); v3 := pg_temp.st_review('su', t3, 'manager', true);
    acc := acc || jsonb_build_array(jsonb_build_array('09 storekeeper as requester: refused as approver, the manager''s one approval dispatches',
      t3 not like 'ERR%' and v->>'lane' = 'manager' and (v->>'final')::boolean and v2->>'error' like '%اللي طلب النقل%' and not (v3 ? 'error')
      and (select status from public.inventory_transfers where id = pg_temp.st_id(t3)) = 'in_transit',
      left(t3, 80) || ' ' || left(coalesce(v::text, ''), 100) || ' | ' || coalesce(v2->>'error', '') || ' | ' || coalesce(v3->>'error', '')));
    -- 10 stock short
    t4 := pg_temp.st_new('ra', 'a1', 'a2', jsonb_build_array(jsonb_build_object('item_id', i1, 'quantity', 999)));
    v := pg_temp.st_row('ka', 'inv_transfer', t4); v2 := pg_temp.st_review('ka', t4, 'storekeeper', true);
    select * into tr from public.inventory_transfers where id = pg_temp.st_id(t4);
    acc := acc || jsonb_build_array(jsonb_build_array('10 stock short: the inbox row is blocked, the approval refused, nothing signed',
      v->>'approve_blocked' like '%لا يكفي%' and v2->>'error' like '%لا يكفي%' and tr.status = 'pending' and tr.storekeeper_by is null,
      left(coalesce(v::text, ''), 140) || ' | ' || coalesce(v2->>'error', '')));
    -- 11 a named receiver keeps the old path
    t5 := pg_temp.st_new('su', 'a1', 'a2', jsonb_build_array(jsonb_build_object('item_id', i1, 'quantity', 1)), pg_temp.st_c('ra_a'));
    acc := acc || jsonb_build_array(jsonb_build_array('11 a named receiver still takes the old path',
      t5 not like 'ERR%' and (select receiver_id::text from public.inventory_transfers where id = pg_temp.st_id(t5)) = pg_temp.st_c('ra_a'), left(t5, 120)));
    -- 12 «النقلات» and «من» stock
    v := pg_temp.st_as('ra', format('select public.inventory_transfers_list(%L::uuid)', a2));
    v2 := pg_temp.st_as('ra', format('select public.inventory_transfer_stock(%L::uuid)', a1));
    v3 := pg_temp.st_as('pu', format('select public.inventory_transfer_stock(%L::uuid)', a1));
    acc := acc || jsonb_build_array(jsonb_build_array('12 «النقلات» (own stores only) and «من» stock (FEFO, expired left out, no cost); no-store user refused',
      exists (select 1 from jsonb_array_elements(v->'transfers') e where e->>'id' = t1 and e->>'status' = 'received'
               and exists (select 1 from jsonb_array_elements(e->'lines') l where l->>'name' like '%محلول%' and jsonb_array_length(l->'lots') = 2))
      and not exists (select 1 from jsonb_array_elements(v->'transfers') e where e->>'id' = t2)
      and exists (select 1 from jsonb_array_elements(v->'stores') e where e->>'id' = a2::text and (e->>'can_receive')::boolean and (e->>'mine')::boolean)
      and exists (select 1 from jsonb_array_elements(v2) e where e->>'item_id' = i2::text and (e->>'available')::numeric = 5 and jsonb_array_length(e->'lots') = 1 and e#>>'{lots,0,lot_number}' = 'T-L2')
      and exists (select 1 from jsonb_array_elements(v2) e where e->>'item_id' = i1::text and (e->>'available')::numeric = 33)
      and v2::text not like '%cost%' and v3 ? 'error',
      left(coalesce(v->>'error', ''), 100) || ' | ' || left(coalesce(v2::text, ''), 200) || ' | ' || coalesce(v3->>'error', '')));
    -- 12b the central store counts as the Sono branch (owner 2026-12-20): central ↔ a Sono store = one branch, central ↔ another branch = two
    insert into public.inventory_branches(id, name) values ('00000000-0000-4000-8000-000000000002', 'الفرع الحالي') on conflict do nothing;
    select id into x from public.inventory_locations where kind = 'central' order by created_at limit 1;
    if x is null then insert into public.inventory_locations(branch_id, name, kind) values (null, 'تجربة مخزن رئيسي', 'central') returning id into x; end if;
    insert into public.inventory_locations(branch_id, name, kind) values ('00000000-0000-4000-8000-000000000002', 'تجربة مخزن سونو', 'substore') returning id into ln;
    insert into public.inventory_transfers(source_id, destination_id, requested_by, receiver_id, note) values (x::uuid, ln, su, null, 'تجربة (rollback)') returning id into t4;
    insert into public.inventory_transfers(source_id, destination_id, requested_by, receiver_id, note) values (x::uuid, b1, su, null, 'تجربة (rollback)') returning id into t5;
    acc := acc || jsonb_build_array(jsonb_build_array('12b central store = Sono branch: central→Sono store one branch, central→other branch two',
      not public.inventory_transfer_cross_branch(t4::uuid) and public.inventory_transfer_cross_branch(t5::uuid)
      and not public.inventory_transfer_cross_branch((select id from public.inventory_transfers where source_id = a1 and destination_id = a2 order by created_at limit 1)),
      public.inventory_transfer_cross_branch(t4::uuid)::text || ' / ' || public.inventory_transfer_cross_branch(t5::uuid)::text));
    -- 13 narrow inbox for receive staff
    v := pg_temp.st_as('ra', 'select public.clinic_review_inbox()'); v2 := pg_temp.st_as('pu', 'select public.clinic_review_inbox()');
    acc := acc || jsonb_build_array(jsonb_build_array('13 receive staff see the inbox narrow; a no-store user does not',
      (v->>'visible')::boolean and (v->>'narrow')::boolean and not coalesce((v2->>'visible')::boolean, false)
      and exists (select 1 from jsonb_array_elements(v->'requests') e where e->>'source' = 'inv_transfer_receive' and e->>'id' = t3),
      left(coalesce(v::text, ''), 120) || ' | ' || left(coalesce(v2::text, ''), 80)));
    raise exception 'st_undo';
  exception when others then
    if sqlerrm <> 'st_undo' then acc := acc || jsonb_build_array(jsonb_build_array('98 block error', false, left(sqlerrm, 200))); end if;
  end;
  insert into st_res(chk, ok, detail) select e->>0, (e->>1)::boolean, e->>2 from jsonb_array_elements(acc) e;
end $t$;
-- >>> rollback >>>
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_xfer() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon, service_role;
grant execute on function public.clinic_review_inbox() to authenticated;
grant execute on function public.clinic_review_inbox() to service_role;
drop function clinic_finance.xfer_final(text, text);
drop function clinic_finance.xfer_short(uuid);

drop function public.inventory_transfer_dismiss(uuid);
drop function public.inventory_transfers_list(uuid);
drop function public.inventory_transfer_stock(uuid);
drop function public.inventory_confirm_transfer(uuid, jsonb, text);

drop function public.inventory_receive_transfer(uuid, jsonb, text);
alter function public.inventory_receive_transfer_before_simple(uuid, jsonb, text) rename to inventory_receive_transfer;
revoke all on function public.inventory_receive_transfer(uuid, jsonb, text) from public, anon, service_role;
grant execute on function public.inventory_receive_transfer(uuid, jsonb, text) to authenticated;
grant execute on function public.inventory_receive_transfer(uuid, jsonb, text) to service_role;

drop function public.inventory_review_transfer(uuid, text, boolean, text);
alter function public.inventory_review_transfer_before_simple(uuid, text, boolean, text) rename to inventory_review_transfer;
revoke all on function public.inventory_review_transfer(uuid, text, boolean, text) from public, anon, service_role;
grant execute on function public.inventory_review_transfer(uuid, text, boolean, text) to authenticated;
grant execute on function public.inventory_review_transfer(uuid, text, boolean, text) to service_role;

drop function public.inventory_create_transfer(uuid, uuid, uuid, jsonb, text);
alter function public.inventory_create_transfer_before_simple(uuid, uuid, uuid, jsonb, text) rename to inventory_create_transfer;
revoke all on function public.inventory_create_transfer(uuid, uuid, uuid, jsonb, text) from public, anon, service_role;
grant execute on function public.inventory_create_transfer(uuid, uuid, uuid, jsonb, text) to authenticated;
grant execute on function public.inventory_create_transfer(uuid, uuid, uuid, jsonb, text) to service_role;

drop function public.inventory_transfer_auto_dispatch(uuid);
drop function public.inventory_transfer_my_lane(uuid);
drop function public.inventory_transfer_approvals_done(uuid);
drop function public.inventory_transfer_keeper_maker(uuid);
drop function public.inventory_transfer_cross_branch(uuid);
drop table public.inventory_transfer_seen;

update public.inventory_transfers set receiver_id = coalesce(received_by, requested_by) where receiver_id is null;
alter table public.inventory_transfers alter column receiver_id set not null;
-- <<< rollback <<<
insert into st_res(chk, ok, detail) values ('14 rollback block restores the inbox and the transfer functions exactly',
  md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = (select vv from st_ctx where kk = 'inbox_md5')
  and (select md5(string_agg(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, ''), '|' order by p.proname))
         from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('inventory_create_transfer', 'inventory_review_transfer', 'inventory_receive_transfer')) = (select vv from st_ctx where kk = 'fn_md5')
  and (select attnotnull::text from pg_attribute where attrelid = 'public.inventory_transfers'::regclass and attname = 'receiver_id') = (select vv from st_ctx where kk = 'notnull')
  and to_regprocedure('public.inventory_confirm_transfer(uuid,jsonb,text)') is null and to_regclass('public.inventory_transfer_seen') is null
  and to_regprocedure('public.inventory_review_transfer_before_simple(uuid,text,boolean,text)') is null,
  concat_ws(' ', case when md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) <> (select vv from st_ctx where kk = 'inbox_md5') then 'inbox body differs' end,
    (select string_agg(p.proname || ' acl=' || coalesce(p.proacl::text, 'null'), '; ' order by p.proname) from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname in ('inventory_create_transfer', 'inventory_review_transfer', 'inventory_receive_transfer')
        and (select md5(string_agg(pg_get_functiondef(q.oid) || coalesce(q.proacl::text, ''), '|' order by q.proname)) from pg_proc q
               where q.pronamespace = 'public'::regnamespace and q.proname in ('inventory_create_transfer', 'inventory_review_transfer', 'inventory_receive_transfer'))
            is distinct from (select vv from st_ctx where kk = 'fn_md5')),
    'notnull=' || (select attnotnull::text from pg_attribute where attrelid = 'public.inventory_transfers'::regclass and attname = 'receiver_id')));
select chk, ok, detail from st_res
union all select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from st_res
order by 1;
rollback;
