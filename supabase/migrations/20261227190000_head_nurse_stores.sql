-- «حركة المخازن»، «الهالك»، «صلاحية الأدوية» for the head nurse (staff request 63; the owner approved building the draft on 2026-12-27).
-- One read-only function, public.nursing_stores(action, p): it writes nothing and no key it returns is a price, a cost or a value.
-- Who: head_nursing, general_manager, super_admin (main or extra role). Everyone else is refused, a plain nurse included. No role is given here.
--   moves  {from, to}  per section: what left the stores, waste, services done and services whose supplies are recorded; per nurse the same; the last moves.
--   waste  {from, to}  every waste / expired row with item, quantity, reason, who, when and store; and the last waste ever recorded.
--   expiry {}          every batch that still has stock: expired, within 3 calendar months (both ends in), later, or without an expiry date.
-- Days are Cairo calendar days (midnight to midnight), at most 93 in one call. Branches as everywhere: public.branch_read_ids(); the central store is for all.
-- «Recorded»: the denominator is the completed services done by a nurse (orders.performed_by; when empty, who pressed «تنفيذ» if a nurse), plus nursing services
--   with no name on them. Consultations are out. A service is recorded when stock left on it, or its usage / added supply / open pack is saved, or
--   «مفيش مستلزمات» was chosen, or its price list has components (the server does not complete such a service until they are used or explained).
-- Section: of a service, its department (anything that is not dental, physiotherapy or skin and beauty is general nursing). Of a move without a service: the item's
--   category, then the store's name, then the section of the nurse who recorded it, else general nursing.
-- No table, trigger, policy or existing function changes. Rollback: supabase/rollbacks/20261227190000_head_nurse_stores.rollback.sql.
-- Live dry-run: tests/head-nurse-stores-live-rollback.sql
begin;
set local lock_timeout = '5s';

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

notify pgrst, 'reload schema';
commit;
