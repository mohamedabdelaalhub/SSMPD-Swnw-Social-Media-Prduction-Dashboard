-- live dry-run of 20261227190000_head_nurse_stores: everything is undone at the end. Invented people, items and services; no real person is signed in.
-- The live rows are read together with the invented ones, so the rows below say only right or wrong and how long a read took, never a name or a live figure.
begin;
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text) on commit drop;
create temp table _before on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) h, (select array_agg(x::text order by x::text) from unnest(p.proacl) x) acl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f';

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.nursing_stores(text, jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.visit_usage') is null or to_regclass('clinic_reception.visit_supply_adds') is null or to_regclass('clinic_reception.open_pack_uses') is null
     or to_regprocedure('public.branch_read_ids()') is null or to_regprocedure('clinic_reception.nurse_section(uuid)') is null
     or to_regprocedure('clinic_reception.is_consultation(uuid)') is null
    then raise exception 'مكونات المخزون أو الاستقبال مش موجودة'; end if;
end $$;

-- physio | dental | beauty, or null when the text names none of them
create function clinic_reception.stores_section(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select case when t ~* '(علاج +طبيعي|فيزيو|physio)' then 'physio' when t ~* '(اسنان|dental)' then 'dental'
              when t ~* '(تجميل|جلدي|ليزر|بشره|القوام|derma|laser|cosmetic)' then 'beauty' end
    from (select translate(coalesce(p, ''), 'أإآةى', 'اااهي') t) x
$$;
revoke all on function clinic_reception.stores_section(text) from public, anon, authenticated;

-- a nurse or a doctor's assistant, working or not: an old day keeps its names
create function clinic_reception.stores_nurse(p_admin uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.admins a where a.id = p_admin and a.role in ('nursing', 'head_nursing', 'doctor_assistant'))
      or exists (select 1 from public.admin_extra_roles x where x.admin_id = p_admin and x.role in ('nursing', 'head_nursing', 'doctor_assistant'))
$$;
revoke all on function clinic_reception.stores_nurse(uuid) from public, anon, authenticated;

-- the name only: never the e-mail, unlike admin_name
create function clinic_reception.stores_name(p_admin uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(nullif(btrim(a.name), ''), 'موظف') from public.admins a where a.id = p_admin
$$;
revoke all on function clinic_reception.stores_name(uuid) from public, anon, authenticated;

-- What left (or came back to) the stores between two moments. One row per item, store, service and save, even when it was taken from two batches.
create function clinic_reception.stores_ops(p_from timestamptz, p_to timestamptz, p_branches uuid[])
returns table(at timestamptz, kind text, item text, unit text, quantity numeric, store text, section text, actor uuid, note text, to_store text)
language sql stable security definer set search_path = pg_catalog, public as $$
  with m as (
    select v.occurred_at, v.movement_type, v.item_id, v.location_id, v.created_by, v.note, v.quantity_delta,
           case when v.reference_type = 'transfer' then v.reference_id end transfer_id, rm.source_id order_id, rm.kind reception_kind
      from public.inventory_movements v
      left join clinic_reception.movements rm on v.reference_type = 'reception' and rm.id = v.reference_id
     where v.occurred_at >= p_from and v.occurred_at < p_to and coalesce(v.reference_type, '') not in ('supplier_return', 'asset_classification')
       and v.movement_type in ('issue', 'sale', 'waste', 'expired', 'transfer_out', 'return')),
  g as (
    select m.occurred_at, m.movement_type, m.item_id, m.location_id, m.created_by, m.transfer_id, m.order_id, m.reception_kind, m.note, sum(m.quantity_delta) q
      from m group by 1, 2, 3, 4, 5, 6, 7, 8, 9 having sum(m.quantity_delta) <> 0),
  who as (select distinct on (g.created_by) g.created_by id, case when clinic_reception.stores_nurse(g.created_by) then clinic_reception.nurse_section(g.created_by) end sec from g)
  select g.occurred_at,
         case when g.q > 0 then 'back' when g.movement_type in ('waste', 'expired') then g.movement_type when g.movement_type = 'transfer_out' then 'transfer' else 'issue' end,
         i.name, i.base_unit, abs(g.q), l.name,
         coalesce(clinic_reception.stores_section(o.snapshot->>'department'), case when o.id is not null then 'general' end, clinic_reception.stores_section(i.category), clinic_reception.stores_section(l.name), who.sec, 'general'),
         g.created_by, case when g.movement_type in ('waste', 'expired') and g.reception_kind is null then nullif(btrim(g.note), '') end, d.name
    from g
    join public.inventory_items i on i.id = g.item_id
    join public.inventory_locations l on l.id = g.location_id and (p_branches is null or l.branch_id is null or l.branch_id = any(p_branches))
    left join clinic_reception.orders o on o.id = g.order_id
    left join public.inventory_transfers t on t.id = g.transfer_id
    left join public.inventory_locations d on d.id = t.destination_id
    left join who on who.id = g.created_by
$$;
revoke all on function clinic_reception.stores_ops(timestamptz, timestamptz, uuid[]) from public, anon, authenticated;

-- The completed services that should carry supplies, and whether they do (the definition is at the top of this file)
create function clinic_reception.stores_services(p_from timestamptz, p_to timestamptz, p_branches uuid[])
returns table(id uuid, at timestamptz, name text, file_no text, section text, nurse uuid, recorded boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  with s as materialized (
    select o.id, coalesce(o.completed_at, o.created_at) at, coalesce(o.snapshot->>'name', sv.name) name, pt.file_no, coalesce(o.snapshot->>'department', sv.department) dept,
           coalesce(o.performed_by, case when clinic_reception.stores_nurse(o.executed_by) then o.executed_by end) nurse, sv.nursing,
           case when jsonb_typeof(o.snapshot->'bom') = 'array' then jsonb_array_length(o.snapshot->'bom') > 0 else false end listed
      from clinic_reception.orders o
      join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live' and (p_branches is null or w.branch_id = any(p_branches))
      join clinic_reception.services sv on sv.id = o.service_id
      join clinic_reception.visits v on v.id = o.visit_id
      join clinic_reception.patients pt on pt.id = v.patient_id
     where o.status = 'completed' and coalesce(o.completed_at, o.created_at) >= p_from and coalesce(o.completed_at, o.created_at) < p_to
       and not clinic_reception.is_consultation(sv.id)),
  -- a service's supplies are saved with it or after it, never before it
  done as materialized (
    select source_id id from clinic_reception.movements where created_at >= p_from and kind in ('included', 'sale') and quantity < 0 and source_id is not null
    union select order_id from clinic_reception.visit_usage where created_at >= p_from
    union select order_id from clinic_reception.visit_supply_adds where created_at >= p_from
    union select order_id from clinic_reception.open_pack_uses where created_at >= p_from
    union select order_id from clinic_reception.patient_supplies where created_at >= p_from and order_id is not null
    union select entity_id from clinic_reception.audit where created_at >= p_from and action = 'performer_execute' and detail->>'no_materials' = 'true')
  select s.id, s.at, s.name, s.file_no, coalesce(clinic_reception.stores_section(s.dept), 'general'),
         s.nurse, s.listed or exists (select 1 from done where done.id = s.id)
    from s where s.nurse is not null or s.nursing
$$;
revoke all on function clinic_reception.stores_services(timestamptz, timestamptz, uuid[]) from public, anon, authenticated;

create function public.nursing_stores(p_action text, p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare
  today date := (now() at time zone 'Africa/Cairo')::date; d1 date; d2 date; t1 timestamptz; t2 timestamptz; soon date; br uuid[]; res jsonb;
begin
  if public.my_admin_id() is null or not (public.has_role('head_nursing') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'الشاشة دي لرئيس التمريض والمدير العام' using errcode = '42501'; end if;
  br := public.branch_read_ids();

  if p_action = 'expiry' then
    soon := (today + interval '3 months')::date;
    return (
      with b as (
        select m.item_id, m.location_id, m.lot_id, sum(m.quantity_delta) q
          from public.inventory_movements m group by 1, 2, 3 having sum(m.quantity_delta) > 0)
      select jsonb_build_object('today', today, 'until', soon, 'rows', coalesce(jsonb_agg(jsonb_build_object(
          'item', i.name, 'unit', i.base_unit, 'quantity', b.q, 'store', l.name, 'lot', nullif(btrim(t.lot_number), ''), 'expiry', t.expiry_date, 'days', t.expiry_date - today,
          'medicine', i.pricing_kind = 'medicine' or i.category ~ '(ادوية|أدوية|دواء|دوا)' or l.name ~ '(ادوية|أدوية|دواء|صيدلية)',
          'state', case when t.expiry_date is null then 'none' when t.expiry_date < today then 'expired' when t.expiry_date <= soon then 'soon' else 'later' end)
          order by t.expiry_date nulls last, i.name, l.name), '[]'))
        from b
        join public.inventory_items i on i.id = b.item_id
        join public.inventory_locations l on l.id = b.location_id and (br is null or l.branch_id is null or l.branch_id = any(br))
        left join public.inventory_lots t on t.id = b.lot_id);
  end if;

  if p_action is null or p_action not in ('moves', 'waste') then raise exception 'إجراء غير معروف'; end if;
  begin d1 := coalesce(nullif(p->>'from', '')::date, today); d2 := coalesce(nullif(p->>'to', '')::date, d1);
  exception when others then raise exception 'راجع التاريخ'; end;
  if d1 > d2 then raise exception 'تاريخ البداية بعد النهاية'; end if;
  if d2 - d1 > 92 then raise exception 'اختار فترة 3 شهور بالكتير'; end if;
  t1 := d1::timestamp at time zone 'Africa/Cairo'; t2 := (d2 + 1)::timestamp at time zone 'Africa/Cairo';
  res := jsonb_build_object('today', today, 'from', d1, 'to', d2);

  if p_action = 'waste' then
    return res || (
      with w as (select * from clinic_reception.stores_ops(t1, t2, br) x where x.kind in ('waste', 'expired'))
      select jsonb_build_object('total', (select count(*) from w),
        'rows', coalesce((select jsonb_agg(jsonb_build_object('at', z.at, 'kind', z.kind, 'item', z.item, 'unit', z.unit, 'quantity', z.quantity, 'store', z.store, 'section', z.section,
            'reason', z.note, 'who', clinic_reception.stores_name(z.actor)) order by z.at desc, z.item) from (select * from w order by w.at desc, w.item limit 1000) z), '[]'),
        'last_at', (select max(m.occurred_at) from public.inventory_movements m join public.inventory_locations l on l.id = m.location_id
                     where m.movement_type in ('waste', 'expired') and (br is null or l.branch_id is null or l.branch_id = any(br)))));
  end if;

  return res || (
    with ops as materialized (select * from clinic_reception.stores_ops(t1, t2, br)),
    sv as materialized (select * from clinic_reception.stores_services(t1, t2, br)),
    used as (select o.actor, max(o.at) last_at, count(*) n from ops o where o.kind in ('issue', 'waste', 'expired') group by o.actor),
    per as (
      select s.nurse, s.section, count(*) total, count(*) filter (where s.recorded) recorded from sv s group by s.nurse, s.section
      union all   -- recorded supplies without a service on their name
      select u.actor, clinic_reception.nurse_section(u.actor), 0, 0 from used u where clinic_reception.stores_nurse(u.actor) and not exists (select 1 from sv s where s.nurse = u.actor))
    select jsonb_build_object(
      'sections', (select jsonb_agg(jsonb_build_object('key', k.key,
          'issued', (select count(*) from ops o where o.section = k.key and o.kind = 'issue'), 'wasted', (select count(*) from ops o where o.section = k.key and o.kind in ('waste', 'expired')),
          'services', (select count(*) from sv s where s.section = k.key), 'recorded', (select count(*) from sv s where s.section = k.key and s.recorded)) order by k.n)
        from (values (1, 'general'), (2, 'dental'), (3, 'physio'), (4, 'beauty')) k(n, key)),
      'people', coalesce((select jsonb_agg(jsonb_build_object('id', r.nurse, 'name', clinic_reception.stores_name(r.nurse), 'section', r.section,
          'total', r.total, 'recorded', r.recorded, 'saves', coalesce(u.n, 0), 'last_at', u.last_at) order by r.total - r.recorded desc, r.section, r.nurse)
        from per r left join used u on u.actor = r.nurse), '[]'),
      'missing', coalesce((select jsonb_agg(jsonb_build_object('nurse', z.nurse, 'section', z.section, 'service', z.name, 'file_no', z.file_no, 'at', z.at) order by z.at)
        from (select * from sv where not sv.recorded order by sv.at desc limit 500) z), '[]'),
      'moves_total', (select count(*) from ops),
      'moves', coalesce((select jsonb_agg(jsonb_build_object('at', z.at, 'kind', z.kind, 'item', z.item, 'unit', z.unit, 'quantity', z.quantity, 'store', z.store, 'to_store', z.to_store,
          'section', z.section, 'who', clinic_reception.stores_name(z.actor), 'reason', z.note) order by z.at desc, z.item)
        from (select * from ops order by ops.at desc, ops.item limit 300) z), '[]')));
end $$;
revoke all on function public.nursing_stores(text, jsonb) from public, anon;
grant execute on function public.nursing_stores(text, jsonb) to authenticated;
-- <<< body <<<

create temp table _w(k text primary key, a uuid default gen_random_uuid(), u uuid default gen_random_uuid(), role text, extra text) on commit drop;
insert into _w(k, role, extra) values ('head', 'head_nursing', null), ('extra', 'nursing', 'head_nursing'), ('general', 'general_manager', null), ('owner', 'super_admin', null),
  ('nurse', 'nursing', null), ('nurse2', 'nursing', null), ('desk', 'reception', null), ('accountant', 'accountant', null), ('manager', 'financial_manager', null), ('off', 'head_nursing', null);
create function pg_temp.w(p_k text) returns uuid language sql as $$ select a from _w where k = p_k $$;
create function pg_temp.act(p_k text) returns void language plpgsql as $$
declare x uuid;
begin
  select u into x from _w where k = p_k;
  perform set_config('request.jwt.claims', case when x is null then '' else jsonb_build_object('sub', x, 'role', 'authenticated')::text end, true), set_config('request.jwt.claim.sub', coalesce(x::text, ''), true);
end $$;
create function pg_temp.call(p_k text, p_action text, p jsonb default '{}') returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.act(p_k);
  begin v := public.nursing_stores(p_action, p); exception when others then v := jsonb_build_object('error', sqlerrm, 'state', sqlstate); end;
  perform pg_temp.act(null); return v;
end $$;
create function pg_temp.keys(p jsonb) returns setof text language sql as $$
  with recursive t(v) as (select p union all select e.value from t cross join lateral (
      select y.value from jsonb_each(case when jsonb_typeof(t.v) = 'object' then t.v else '{}' end) y union all select z.value from jsonb_array_elements(case when jsonb_typeof(t.v) = 'array' then t.v else '[]' end) z) e)
  select distinct k from t cross join lateral jsonb_object_keys(case when jsonb_typeof(t.v) = 'object' then t.v else '{}' end) k
$$;

do $t$
declare
  d date := (now() at time zone 'Africa/Cairo')::date; lim date := ((now() at time zone 'Africa/Cairo')::date + interval '3 months')::date; ago date := d - 40;
  v jsonb; v0 jsonb; x jsonb; r record; o record; it uuid; loc uuid; lots uuid[] := '{}'; l uuid; o1 uuid := gen_random_uuid(); o2 uuid := gen_random_uuid(); n0 bigint; ms text := ''; t0 timestamptz; e date;
begin
  insert into public.admins(id, user_id, name, email, role, active) select a, u, 'تجربة ' || k, k || '-' || left(a::text, 8) || '@example.invalid', role, k <> 'off' from _w;
  insert into public.admin_extra_roles(admin_id, role) select a, extra from _w where extra is not null;

  for r in select k from _w where k in ('head', 'extra', 'general', 'owner') loop
    insert into _r select 1, bool_and(not (pg_temp.call(r.k, z) ? 'error')), 'opens all three: ' || r.k || coalesce(' ' || string_agg(pg_temp.call(r.k, z)->>'error', ' / '), '') from unnest(array['moves', 'waste', 'expiry']) z; end loop;
  for r in select k from _w where k in ('nurse', 'desk', 'accountant', 'manager', 'off') loop
    insert into _r select 2, bool_and(pg_temp.call(r.k, z)->>'state' = '42501'), 'refused in all three: ' || r.k from unnest(array['moves', 'waste', 'expiry']) z; end loop;

  -- the live rows, at the longest period: how long, and which keys
  for r in select * from unnest(array['moves', 'waste', 'expiry']) z(a) loop
    t0 := clock_timestamp(); v := pg_temp.call('owner', r.a, jsonb_build_object('from', d - 92, 'to', d)); ms := ms || r.a || ' ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms, ';
    insert into _r select 3, not (v ? 'error') and not exists (select 1 from pg_temp.keys(v) k where k ~* '(cost|price|amount|value|sale|profit|margin|fee|revenue|money|debit|credit)'), 'live rows, no money key: ' || r.a || coalesce(' ' || (v->>'error'), '');
  end loop;
  insert into _r values (4, true, '93 days read in: ' || ms);

  -- an invented item in a real store
  select i.id into loc from public.inventory_locations i where i.active and i.branch_id = public.default_branch_id() order by i.id limit 1;
  if loc is null then raise exception 'no store in the main branch'; end if;
  perform pg_temp.act('owner');
  insert into public.inventory_items(name, category, base_unit, created_by) values ('دواء تجربة rollback', 'أدوية', 'علبة', pg_temp.w('owner')) returning id into it;
  foreach e in array array[d - 1, d, lim, lim + 1, null] loop
    insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, created_by) values (it, 'RB-' || coalesce(e::text, 'none'), e, 5, 0, pg_temp.w('owner')) returning id into l; lots := lots || l;
    insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, reference_type, note, created_by) values (it, loc, l, 'opening_balance', 5, 0, 'import', 'تجربة (rollback)', pg_temp.w('owner'));
  end loop;
  v := pg_temp.call('head', 'expiry');
  insert into _r select 5, string_agg(z->>'state', ',' order by z->>'expiry' nulls last) = 'expired,soon,soon,later,none' and bool_and((z->>'medicine')::boolean), 'yesterday = expired, today and exactly 3 months = soon, a day later = later, no date = listed alone'
    from jsonb_array_elements(v->'rows') z where z->>'item' = 'دواء تجربة rollback';
  insert into _r select 6, coalesce(bool_and(ok), true), 'expired first, no date last' from (select (z.v->>'expiry') is not null or lead(z.v->>'expiry') over (order by z.i) is null ok from jsonb_array_elements(v->'rows') with ordinality z(v, i)) q;

  -- waste at the two ends of a Cairo day
  v0 := pg_temp.call('head', 'waste', jsonb_build_object('from', d, 'to', d));
  perform pg_temp.act('owner');
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, note, created_by, occurred_at) values
    (it, loc, lots[2], 'waste', -1, 0, 'سبب تجربة', pg_temp.w('nurse'), d::timestamp at time zone 'Africa/Cairo'),
    (it, loc, lots[2], 'waste', -1, 0, 'سبب تجربة', pg_temp.w('nurse'), d::timestamp at time zone 'Africa/Cairo' - interval '1 second');
  v := pg_temp.call('head', 'waste', jsonb_build_object('from', d, 'to', d)); x := pg_temp.call('head', 'waste', jsonb_build_object('from', d - 1, 'to', d));
  insert into _r select 7, (v->>'total')::int = (v0->>'total')::int + 1 and (select count(*) from jsonb_array_elements(x->'rows') z where z->>'item' = 'دواء تجربة rollback') = 2
    and exists (select 1 from jsonb_array_elements(v->'rows') z where z->>'reason' = 'سبب تجربة' and z->>'who' = 'تجربة nurse'), 'waste: midnight is today, a second before is yesterday; reason and who are shown';

  -- one service without supplies and one with, copied from a real completed service, on an invented nurse and an old day. The triggers of the reception are off for the copy only.
  select z.* into o from clinic_reception.orders z join clinic_reception.workspaces w on w.id = z.workspace_id and w.mode = 'live' and w.branch_id = public.default_branch_id()
   where z.status = 'completed' and not clinic_reception.is_consultation(z.service_id) order by z.completed_at desc nulls last limit 1;
  if o.id is null then insert into _r values (8, false, 'no completed service on the live side to copy');
  else
    v0 := pg_temp.call('head', 'moves', jsonb_build_object('from', ago, 'to', ago));
    perform set_config('session_replication_role', 'replica', true);
    insert into clinic_reception.orders(id, workspace_id, visit_id, service_id, provider_id, quantity, price, discount, snapshot, status, created_by, created_at, completed_at, executed_by, performed_by)
      select z, o.workspace_id, o.visit_id, o.service_id, o.provider_id, 1, 0, 0, (o.snapshot - 'bom') || '{"name":"خدمة تجربة rollback","department":"الاسنان"}', 'completed', pg_temp.w('desk'), ago::timestamp at time zone 'Africa/Cairo',
             ago::timestamp at time zone 'Africa/Cairo', pg_temp.w('desk'), pg_temp.w(case when z = o1 then 'nurse' else 'nurse2' end) from unnest(array[o1, o2]) z;
    insert into clinic_reception.visit_usage(workspace_id, visit_id, order_id, service_day, status, created_by) values (o.workspace_id, o.visit_id, o2, ago, 'none', pg_temp.w('desk'));
    perform set_config('session_replication_role', 'origin', true);
    v := pg_temp.call('head', 'moves', jsonb_build_object('from', ago, 'to', ago)); x := pg_temp.call('head', 'moves', jsonb_build_object('from', ago - 1, 'to', ago - 1));
    insert into _r select 8, (v#>>'{sections,1,services}')::int = (v0#>>'{sections,1,services}')::int + 2 and (v#>>'{sections,1,recorded}')::int = (v0#>>'{sections,1,recorded}')::int + 1, 'dental: two services more, one of them recorded';
    insert into _r select 9, exists (select 1 from jsonb_array_elements(v->'missing') z where z->>'nurse' = pg_temp.w('nurse')::text) and not exists (select 1 from jsonb_array_elements(v->'missing') z where z->>'nurse' = pg_temp.w('nurse2')::text)
      and not exists (select 1 from jsonb_array_elements(x->'people') z where z->>'id' = pg_temp.w('nurse')::text), 'the nurse with nothing recorded is listed, the one with «مفيش مستلزمات» is not; the day before does not have them';
  end if;
  select count(*) into n0 from public.inventory_movements; perform pg_temp.call('head', z) from unnest(array['moves', 'waste', 'expiry']) z;
  insert into _r select 10, count(*) = n0, 'reading writes no movement' from public.inventory_movements;
exception when others then insert into _r values (99, false, 'stopped: ' || sqlerrm);
end $t$;
insert into _r select 11, not has_function_privilege('anon', 'public.nursing_stores(text, jsonb)', 'execute') and not has_function_privilege('authenticated', 'clinic_reception.stores_ops(timestamptz, timestamptz, uuid[])', 'execute')
  and not has_function_privilege('authenticated', 'clinic_reception.stores_services(timestamptz, timestamptz, uuid[])', 'execute'), 'signed-in people only, and the helpers are closed';

-- >>> rollback >>>
do $$ begin if to_regprocedure('public.nursing_stores(text, jsonb)') is null then raise exception 'مش متطبّق'; end if; end $$;
drop function public.nursing_stores(text, jsonb);
drop function clinic_reception.stores_services(timestamptz, timestamptz, uuid[]);
drop function clinic_reception.stores_ops(timestamptz, timestamptz, uuid[]);
drop function clinic_reception.stores_name(uuid);
drop function clinic_reception.stores_nurse(uuid);
drop function clinic_reception.stores_section(text);
-- <<< rollback <<<
insert into _r select 12, not exists (
    (select sig, h, acl from _before except select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f')
    union all
    (select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f' except select sig, h, acl from _before)),
  'the rollback restores every function and grant exactly';
select n, case when ok then 'PASS' else 'FAIL' end result, what from _r order by n;
rollback;
