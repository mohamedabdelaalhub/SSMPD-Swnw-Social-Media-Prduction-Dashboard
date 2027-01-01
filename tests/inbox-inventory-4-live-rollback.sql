-- Live dry-run of 20261220010000_inbox_inventory_4 (inventory in «للمراجعة النهاردة») — ONE transaction ending in ROLLBACK: nothing kept.
-- Actors are THROWAWAY rows (rolled back): a super_admin (checker), a financial_manager (maker) and a page_manager.
-- 00 the body applies · 01 as the super admin every pending row the RPCs let him decide is listed (per source = the table's pending count with
-- the RPC's own filters) with source, id, rpc, action · 02 the orange count grows by exactly the not-mine new rows · 03 nothing new for the
-- page_manager · 04 the previous body still answers the same · 05 the rollback block (verbatim) restores the previous inbox.
-- 06–10 one THROWAWAY pending row of each kind made by the throwaway financial_manager in the central store, on an existing active item used
-- only as a foreign key (a staff supply request, an issue request, a transfer to an active sub-store, a submitted count without differences, an
-- empty count import): the super admin sees each with the right rpc/action (transfer: the manager lane), the maker never as decidable, the
-- page_manager never; then the super admin decides each with exactly the arguments the button sends — the issue request and the count
-- (no difference → no stock movement) are APPROVED unless the inbox says approval is blocked, the supply request, the transfer and the import are
-- REJECTED (approving would move stock) — all leave the list and the count drops. No names printed.
begin;
set local statement_timeout = '60s';
create temp table i4_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table i4_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare su uuid := gen_random_uuid(); pu uuid := gen_random_uuid(); mu uuid := gen_random_uuid();
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (su, 'authenticated', 'authenticated', 'i4-su-dryrun-' || left(su::text, 8) || '@invalid.test', now(), now()),
    (pu, 'authenticated', 'authenticated', 'i4-pg-dryrun-' || left(pu::text, 8) || '@invalid.test', now(), now()),
    (mu, 'authenticated', 'authenticated', 'i4-fm-dryrun-' || left(mu::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (su, 'i4-su-dryrun-' || left(su::text, 8) || '@invalid.test', 'تجربة مراجعة (rollback)', 'super_admin', true),
    (pu, 'i4-pg-dryrun-' || left(pu::text, 8) || '@invalid.test', 'تجربة صفحات (rollback)', 'page_manager', true),
    (mu, 'i4-fm-dryrun-' || left(mu::text, 8) || '@invalid.test', 'تجربة مالية (rollback)', 'financial_manager', true);
  insert into i4_ctx values ('su', su), ('pu', pu), ('mu', mu), ('ma', (select id from public.admins where user_id = mu)),
    ('inbox_md5', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)));
end $pre$;
do $old$
declare v jsonb; su text := (select vv from i4_ctx where kk = 'su');
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  insert into i4_ctx values ('old_v', v::text);
end $old$;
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
insert into i4_res(chk, ok, detail) values ('00 body applied', to_regprocedure('clinic_finance.review_inbox_before_inv4()') is not null, '');
do $chk$
declare su text := (select vv from i4_ctx where kk = 'su'); pu text := (select vv from i4_ctx where kk = 'pu'); old jsonb := (select vv::jsonb from i4_ctx where kk = 'old_v');
  v jsonb; vp jsonb; vb jsonb; src text; got int; want int; ok_all boolean := true; det text := ''; n_new int; mine_n int; bad int;
  srcs text[] := array['inv_supply', 'inv_request', 'inv_transfer', 'inv_count', 'inv_import'];
  q text[] := array[
    'select count(*) from public.inventory_requests r join public.inventory_locations l on l.id = r.supply_location_id and l.active where r.staff_supply and r.status = ''pending''',
    'select count(*) from public.inventory_requests where not staff_supply and status = ''pending''',
    'select count(*) from public.inventory_transfers t where t.status = ''pending'' and t.manager_by is null and exists (select 1 from public.inventory_locations l where l.id in (t.source_id, t.destination_id) and l.active)',
    'select count(*) from public.inventory_count_sessions s join public.inventory_locations l on l.id = s.location_id and l.active where s.status = ''submitted''',
    'select count(*) from public.inventory_import_batches b join public.inventory_locations l on l.id = b.location_id and l.active where b.status = ''pending'''];
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  vb := clinic_finance.review_inbox_before_inv4();   -- same claims, as the owner (authenticated has no USAGE on clinic_finance)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pu, true);
  execute 'set local role authenticated';
  vp := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  for i in 1 .. 5 loop
    src := srcs[i];
    begin execute q[i] into want; exception when others then want := -1; end;
    select count(*) into got from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where e->>'source' = src;
    det := det || src || ' ' || got || '/' || want || '; ';
    if got <> want then ok_all := false; end if;
  end loop;
  select count(*) into bad from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e
   where e->>'source' = any(srcs) and (e->>'id' is null or e->>'rpc' is null or e->>'action' is null or e->>'mine' is null or e ? 'workspace_id');
  insert into i4_res(chk, ok, detail) values ('01 super admin sees every pending row of the five (rpc, action)', ok_all and bad = 0, det || bad || ' bad');
  select count(*), count(*) filter (where (e->>'mine')::boolean) into n_new, mine_n
    from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where e->>'source' = any(srcs);
  insert into i4_res(chk, ok, detail) values ('02 list and orange count grow by the new rows',
    jsonb_array_length(coalesce(v->'requests', '[]'::jsonb)) = jsonb_array_length(coalesce(old->'requests', '[]'::jsonb)) + n_new
    and coalesce((v#>>'{counts,requests}')::int, 0) = coalesce((old#>>'{counts,requests}')::int, 0) + n_new - mine_n,
    'new=' || n_new || ' mine=' || mine_n);
  select count(*) into bad from jsonb_array_elements(coalesce(vp->'requests', '[]'::jsonb)) e where e->>'source' = any(srcs);
  insert into i4_res(chk, ok, detail) values ('03 nothing new for the page_manager', bad = 0, bad || ' rows');
  insert into i4_res(chk, ok, detail) values ('04 the previous body answers as before (same rows, same count)',
    jsonb_array_length(coalesce(vb->'requests', '[]'::jsonb)) = jsonb_array_length(coalesce(old->'requests', '[]'::jsonb))
    and vb#>>'{counts,requests}' is not distinct from old#>>'{counts,requests}', '');
end $chk$;
-- ===== seeded rows
do $seed$
declare ma uuid := (select vv::uuid from i4_ctx where kk = 'ma'); central uuid := '00000000-0000-4000-8000-000000000001';
  item uuid; sub uuid; x uuid; k text; note text := ''; n_ok int := 0;
begin
  select i.id into item from public.inventory_items i where i.active order by i.created_at limit 1;
  select l.id into sub from public.inventory_locations l where l.active and l.id <> central order by l.created_at limit 1;
  foreach k in array array['inv_supply', 'inv_request', 'inv_transfer', 'inv_count', 'inv_import'] loop
    begin
      x := null;
      if item is null then raise exception 'no active item'; end if;
      if k = 'inv_supply' then
        insert into public.inventory_requests(request_type, status, requester_id, note, staff_supply, supply_location_id)
          values ('issue', 'pending', ma, 'تجربة اختبار (rollback)', true, central) returning id into x;
        insert into public.inventory_request_lines(request_id, item_id, quantity) values (x, item, 1);
      elsif k = 'inv_request' then
        insert into public.inventory_requests(request_type, status, requester_id, note) values ('issue', 'pending', ma, 'تجربة اختبار (rollback)') returning id into x;
        insert into public.inventory_request_lines(request_id, item_id, quantity) values (x, item, 1);
      elsif k = 'inv_transfer' then
        if sub is null then raise exception 'no active sub-store'; end if;
        insert into public.inventory_transfers(source_id, destination_id, requested_by, receiver_id, note)
          values (central, sub, ma, ma, 'تجربة اختبار (rollback)') returning id into x;
        insert into public.inventory_transfer_lines(transfer_id, item_id, quantity) values (x, item, 1);
      elsif k = 'inv_count' then
        insert into public.inventory_count_sessions(title, status, assigned_to, created_by, submitted_at, note, location_id)
          values ('i4 dryrun', 'submitted', ma, ma, now(), 'تجربة اختبار (rollback)', central) returning id into x;
        insert into public.inventory_count_lines(session_id, item_id, system_quantity, counted_quantity)
          values (x, item, public.inventory_location_balance(central, item, null, false), public.inventory_location_balance(central, item, null, false));
      else
        insert into public.inventory_import_batches(location_id, mode, as_of, fingerprint, filename, payload, created_by)
          values (central, 'count', now(), 'i4-dryrun-' || gen_random_uuid(), 'dryrun.xlsx', '[]'::jsonb, ma) returning id into x;
      end if;
      insert into i4_ctx values ('id_' || k, x); n_ok := n_ok + 1;
    exception when others then note := note || k || ': ' || left(sqlerrm, 90) || '; '; end;
  end loop;
  insert into i4_res(chk, ok, detail) values ('06 five throwaway pending rows seeded (maker = throwaway financial_manager)', n_ok = 5,
    n_ok || '/5 ' || coalesce(nullif(note, ''), 'ok'));
end $seed$;
do $seen$
declare su text := (select vv from i4_ctx where kk = 'su'); mu text := (select vv from i4_ctx where kk = 'mu'); pu text := (select vv from i4_ctx where kk = 'pu');
  v jsonb; vm jsonb; vp jsonb; e jsonb; k text; ok1 boolean := true; ok2 boolean := true; ok3 boolean := true; d1 text := ''; d2 text := ''; d3 text := '';
  ks text[] := array['inv_supply', 'inv_request', 'inv_transfer', 'inv_count', 'inv_import'];
  rpcs text[] := array['inventory_supply_process', 'inventory_review_request', 'inventory_review_transfer', 'inventory_approve_count', 'inventory_approve_import'];
  acts text[] := array['dispatch', 'review', 'manager', 'approve', 'approve'];
  ids jsonb := (select coalesce(jsonb_object_agg(substr(kk, 4), vv), '{}'::jsonb) from i4_ctx where kk like 'id\_%');
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mu, true);
  execute 'set local role authenticated';
  vm := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pu, true);
  execute 'set local role authenticated';
  vp := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  for i in 1 .. 5 loop
    k := ks[i];
    if ids->>k is null then continue; end if;
    e := null;
    select q into e from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q where q->>'source' = k and q->>'id' = ids->>k;
    if e is null or e->>'rpc' <> rpcs[i] or e->>'action' <> acts[i] or coalesce((e->>'mine')::boolean, true)
       or (k = 'inv_transfer' and e->>'lane' is distinct from 'manager') or (k = 'inv_count' and e->>'approve_only' is distinct from 'true') then
      ok1 := false; d1 := d1 || k || ' ' || coalesce(e->>'rpc', 'missing') || '/' || coalesce(e->>'action', '-') || ' mine=' || coalesce(e->>'mine', '-') || '; ';
    else d1 := d1 || k || ' ok' || case when e->>'approve_blocked' is not null then ' (blocked)' else '' end || '; '; end if;
    e := null;
    select q into e from jsonb_array_elements(coalesce(vm->'requests', '[]'::jsonb)) q where q->>'source' = k and q->>'id' = ids->>k;
    if e is not null and not coalesce((e->>'mine')::boolean, false) then ok2 := false; d2 := d2 || k || ' decidable by maker; '; end if;
    if exists (select 1 from jsonb_array_elements(coalesce(vp->'requests', '[]'::jsonb)) q where q->>'id' = ids->>k) then
      ok3 := false; d3 := d3 || k || '; '; end if;
  end loop;
  insert into i4_ctx values ('c_chk', coalesce(v#>>'{counts,requests}', '0'));
  insert into i4_res(chk, ok, detail) values ('07 checker sees each seeded row, not mine, with the right rpc/action (transfer: manager lane)', ok1, d1);
  insert into i4_res(chk, ok, detail) values ('08 maker never gets a decidable seeded row', ok2, coalesce(nullif(d2, ''), 'ok'));
  insert into i4_res(chk, ok, detail) values ('09 page_manager sees none of the seeded rows', ok3, coalesce(nullif(d3, ''), 'ok'));
end $seen$;
do $decide$
declare su text := (select vv from i4_ctx where kk = 'su'); v jsonb; e jsonb; r text; det text := ''; ok_all boolean := true; n_dec int := 0; gone int; n_after int;
  ids jsonb := (select coalesce(jsonb_object_agg(substr(kk, 4), vv), '{}'::jsonb) from i4_ctx where kk like 'id\_%'); rows jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  select coalesce(jsonb_agg(q), '[]'::jsonb) into rows from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q
   where q->>'id' in (select value from jsonb_each_text(ids)) and q->>'source' in (select key from jsonb_each_text(ids));
  for e in select * from jsonb_array_elements(rows) loop
    begin
      execute 'set local role authenticated';
      if e->>'source' = 'inv_supply' then
        perform public.inventory_supply_process(p_id => (e->>'id')::uuid, p_action => 'reject', p_note => 'اختبار رفض (rollback)'); r := 'rejected';
      elsif e->>'source' = 'inv_request' then
        perform public.inventory_review_request(p_id => (e->>'id')::uuid, p_approve => e->>'approve_blocked' is null, p_note => 'اختبار (rollback)');
        r := case when e->>'approve_blocked' is null then 'approved' else 'rejected' end;
      elsif e->>'source' = 'inv_transfer' then
        perform public.inventory_review_transfer(p_id => (e->>'id')::uuid, p_lane => e->>'lane', p_approve => false, p_note => 'اختبار رفض (rollback)'); r := 'rejected';
      elsif e->>'source' = 'inv_count' then
        if e->>'approve_blocked' is not null then raise exception 'count blocked: %', e->>'approve_blocked'; end if;
        perform public.inventory_approve_count(p_session_id => (e->>'id')::uuid); r := 'approved';
      else
        perform public.inventory_approve_import(p_id => (e->>'id')::uuid, p_approve => false); r := 'rejected';
      end if;
      execute 'reset role';
      n_dec := n_dec + 1;
    exception when others then r := 'refused: ' || left(sqlerrm, 90); ok_all := false; end;
    execute 'reset role';
    det := det || (e->>'source') || ' ' || r || '; ';
  end loop;
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  select count(*) into gone from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q where q->>'id' in (select value from jsonb_each_text(ids));
  n_after := coalesce((v#>>'{counts,requests}')::int, 0);
  insert into i4_res(chk, ok, detail) values ('10 each seeded row decided by its listed rpc as the checker; all gone, count drops by that many',
    ok_all and n_dec = jsonb_array_length(rows) and gone = 0 and n_after = (select vv::int from i4_ctx where kk = 'c_chk') - n_dec,
    det || 'decided ' || n_dec || ' count ' || (select vv from i4_ctx where kk = 'c_chk') || '→' || n_after);
end $decide$;
-- >>> rollback >>>
drop function public.clinic_review_inbox();
drop function clinic_finance.inbox4_block(text, uuid);
drop function clinic_finance.inbox4_fresh_stock(uuid, uuid);
alter function clinic_finance.review_inbox_before_inv4() set schema public;
alter function public.review_inbox_before_inv4() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< rollback <<<
insert into i4_res(chk, ok, detail) values ('05 rollback block restores the previous inbox exactly',
  to_regprocedure('clinic_finance.review_inbox_before_inv4()') is null and to_regprocedure('clinic_finance.inbox4_block(text,uuid)') is null
  and to_regprocedure('clinic_finance.inbox4_fresh_stock(uuid,uuid)') is null
  and md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = (select vv from i4_ctx where kk = 'inbox_md5')
  and has_function_privilege('authenticated', 'public.clinic_review_inbox()', 'execute')
  and not has_function_privilege('anon', 'public.clinic_review_inbox()', 'execute'), '');
select chk, ok, detail from i4_res
union all select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from i4_res
order by 1;
rollback;
