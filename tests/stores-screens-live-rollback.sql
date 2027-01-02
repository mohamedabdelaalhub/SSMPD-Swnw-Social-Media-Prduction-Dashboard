-- live dry-run of 20270103210000_stores_screens: everything is undone at the end. Invented people, items and amounts; no real person is signed in.
begin;
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text) on commit drop;
create temp table _before on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) h, (select array_agg(x::text order by x::text) from unnest(p.proacl) x) acl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f';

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

create temp table _w(k text primary key, id uuid not null default gen_random_uuid(), u uuid not null default gen_random_uuid()) on commit drop;
insert into _w(k) values ('desk'), ('accountant'), ('manager'), ('general'), ('owner');
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'sts-' || left(u::text, 8) || '@invalid.test', now(), now() from _w;
insert into public.admins(id, user_id, email, name, role, active) select id, u, 'sts-' || left(u::text, 8) || '@invalid.test', 'تجربة ' || k || ' (rollback)',
  case k when 'owner' then 'super_admin' when 'general' then 'general_manager' when 'manager' then 'financial_manager' when 'accountant' then 'accountant' else 'reception' end, true from _w;
insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update) select id, 'accounting', true, true, true from _w where k in ('accountant', 'manager');
insert into public.admin_active_branch(admin_id, branch_id) select id, public.default_branch_id() from _w where public.default_branch_id() is not null on conflict (admin_id) do update set branch_id = excluded.branch_id;
create function pg_temp.w(p text) returns uuid language sql as $f$ select id from _w where k = p $f$;
create function pg_temp.call(p_who text, p_action text, p jsonb default '{}') returns jsonb language plpgsql as $f$
declare s text; v jsonb; m text; hh text; home text := current_user; begin
  select u::text into s from _w where k = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', s, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', s, true), set_config('role', 'authenticated', true);
  begin v := public.inventory_stores(p_action, p);
  exception when others then get stacked diagnostics m = message_text, hh = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', hh); end;
  perform set_config('role', home, true), set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;

do $t$
declare v jsonb; x jsonb; y jsonb; br uuid; br2 uuid; st uuid; it uuid := gen_random_uuid(); e0 bigint; m0 bigint; t0 timestamptz; nm text := 'مخزن تجربة ' || left(gen_random_uuid()::text, 8);
begin
  br := public.default_branch_id(); select b.id into br2 from public.inventory_branches b where b.active and b.id <> br limit 1;
  t0 := clock_timestamp(); v := pg_temp.call('manager', 'list');
  insert into _r values (1, not v ? 'error' and (v->>'all')::boolean and (v->>'can_save')::boolean and not (v->>'can_stop')::boolean and jsonb_array_length(v->'stores') = (select count(*) from public.inventory_locations l where coalesce(l.branch_id, br) = br),
    'the financial manager reads every store, read in ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms ' || coalesce(v->>'error', ''));
  insert into _r values (2, (v->>'value')::numeric = (select sum((s->>'value')::numeric) from jsonb_array_elements(v->'stores') s) and (v->>'ledger')::numeric = (select coalesce(sum(debit - credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where l.account = '1131' and coalesce(e.branch_id, br) = br), 'the total is the stores added up, and the books figure is account 1131');
  x := pg_temp.call('accountant', 'list'); insert into _r values (3, not x ? 'error' and jsonb_array_length(x->'stores') = 0 and x->>'ledger' is null and not (x->>'can_save')::boolean, 'an accountant with no store assigned reads none and no comparison');
  insert into _r values (4, pg_temp.call('desk', 'list') ? 'error', 'a receptionist is refused');
  select jsonb_agg(jsonb_build_object('ok', (s->>'value')::numeric = (z.r->>'value')::numeric and abs((select coalesce(sum((q->>'value')::numeric), 0) from jsonb_array_elements(z.r->'rows') q) - (s->>'value')::numeric) < 1)) into y
    from jsonb_array_elements(v->'stores') s cross join lateral (select pg_temp.call('general', 'stock', jsonb_build_object('id', s->>'id')) r) z;
  insert into _r values (5, not exists (select 1 from jsonb_array_elements(y) q where not coalesce((q->>'ok')::boolean, false)), 'every store opens and its lines add up to its value in the list');
  e0 := (select count(*) from clinic_finance.entries); m0 := (select count(*) from public.inventory_movements);
  x := pg_temp.call('manager', 'save', jsonb_build_object('name', nm, 'branch', br, 'main', false, 'notes', '')); st := (x->>'id')::uuid;
  insert into _r values (6, x->>'status' = 'created', 'the financial manager adds a store ' || coalesce(x->>'error', ''));
  insert into _r values (7, pg_temp.call('manager', 'save', jsonb_build_object('name', nm, 'branch', br)) ? 'error', 'the same name twice is refused');
  x := pg_temp.call('manager', 'save', jsonb_build_object('id', st, 'name', nm || ' ب', 'notes', '')); insert into _r values (8, x->>'status' = 'saved' and (select name from public.inventory_locations where id = st) = nm || ' ب', 'and renames it');
  insert into _r values (9, pg_temp.call('manager', 'save', jsonb_build_object('id', st, 'name', nm, 'active', false)) ? 'error' and pg_temp.call('accountant', 'save', jsonb_build_object('name', nm || ' ج', 'branch', br)) ? 'error', 'but does not stop it, and an accountant adds nothing');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from _w where k = 'owner'), 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', (select u::text from _w where k = 'owner'), true);
  insert into public.inventory_items(id, name, base_unit, created_by) values (it, 'صنف تجربة ' || left(it::text, 8), 'قطعة', pg_temp.w('owner'));
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, note, created_by) values (it, st, 'opening_balance', 10, 6, 'opening', 'تجربة (rollback)', pg_temp.w('owner'));
  x := pg_temp.call('general', 'stock', jsonb_build_object('id', st)); insert into _r values (10, (x->>'value')::numeric = 60 and (x#>>'{rows,0,quantity}')::numeric = 10 and (x#>>'{rows,0,cost}')::numeric = 6, 'ten pieces at 6 show as 60');
  x := pg_temp.call('general', 'save', jsonb_build_object('id', st, 'name', nm, 'active', false)); insert into _r values (11, x->>'hint' = 'busy', 'a store with goods does not stop: ' || coalesce(x->>'error', 'it stopped'));
  delete from public.inventory_movements where item_id = it;
  x := pg_temp.call('general', 'save', jsonb_build_object('id', st, 'name', nm, 'active', false)); insert into _r values (12, x->>'status' = 'saved', 'an empty one stops ' || coalesce(x->>'error', ''));
  x := pg_temp.call('owner', 'save', jsonb_build_object('id', st, 'name', nm, 'active', true)); insert into _r values (13, x->>'status' = 'saved', 'and runs again ' || coalesce(x->>'error', ''));
  -- the other branch: no store of this one, and nothing of this one opens or changes from it
  if br2 is null then insert into _r values (16, true, 'one branch only on this server');
  else
    update public.admin_active_branch set branch_id = br2 where admin_id = pg_temp.w('manager');
    x := pg_temp.call('manager', 'list');
    insert into _r values (16, not x ? 'error' and not exists (select 1 from jsonb_array_elements(x->'stores') q join public.inventory_locations l on l.id = (q->>'id')::uuid where coalesce(l.branch_id, br) <> br2)
      and pg_temp.call('manager', 'stock', jsonb_build_object('id', st)) ? 'error' and pg_temp.call('manager', 'save', jsonb_build_object('id', st, 'name', nm || ' د')) ? 'error' and pg_temp.call('manager', 'save', jsonb_build_object('name', nm || ' هـ', 'branch', br)) ? 'error',
      'from the other branch: none of these stores is listed, opened, renamed or added ' || coalesce(x->>'error', ''));
  end if;
  insert into _r values (14, (select count(*) from clinic_finance.entries) = e0 and (select count(*) from public.inventory_movements) = m0, 'no entry and no movement came from these screens');
end $t$;

-- >>> rollback >>>
do $$ begin
  if to_regprocedure('public.inventory_stores(text, jsonb)') is null then raise exception 'الملف غير مطبّق'; end if;
  if exists (select 1 from public.inventory_locations where notes <> '') then raise exception 'توجد ملاحظات مكتوبة على مخازن، والتراجع يمسحها'; end if;
end $$;
drop function public.inventory_stores(text, jsonb);
drop function clinic_finance.store_busy(uuid);
alter table public.inventory_locations drop column notes;
-- <<< rollback <<<
insert into _r select 15, not exists (
    (select sig, h, acl from _before except select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f')
    union all
    (select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f' except select sig, h, acl from _before)),
  'the rollback restores every function and grant exactly';
select n, case when ok then 'PASS' else 'FAIL' end result, what from _r order by n;
rollback;
