-- Live dry-run of 20261214120000_dental_open_pack — ONE transaction ending in ROLLBACK (nothing kept, nothing sent).
-- Fixture: a THROWAWAY reception patient + an OPEN visit with three ordered dental services (real dental doctor / service / store of the
-- live Sono workspace, catalog read only) — created inside the transaction; no real patient, booking or shift is touched. A THROWAWAY
-- item (+ its inventory item) with 5 units received into the dental store is created and enabled for the open pack INSIDE the
-- transaction — no real item or real stock is used. Calls run as a super admin (performer + editor) and a plain reception member (own JWT, docs/LIVE-TESTS.md snippet).
-- Output: one table + «999 all checks». Ids / quantities only.
begin;
set local statement_timeout = '120s';
create temp table dp_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table dp_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.dp_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.dp_call(fn text, ws uuid, a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  if fn = 'performer' then r := public.clinic_reception_performer(ws, a, p); else r := public.clinic_reception_open_pack(ws, a, p); end if;
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
do $pre$
declare ws uuid; ru uuid; ra uuid; su uuid; sa uuid; prov uuid; svc record; loc uuid; it uuid; inv uuid; ilt uuid; lt uuid; pt uuid; ap uuid; vi uuid; o1 uuid; o2 uuid; o3 uuid; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', no privileged extra role
  select xr_a.id, xr_a.user_id into ra, ru from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at limit 1;
  select a.id, a.user_id into sa, su from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.created_at limit 1;
  select s.* into svc from clinic_reception.services s where s.workspace_id = ws and s.active and coalesce(s.department, '') ~ '(اسنان|أسنان|dental)' order by s.price limit 1;
  select p.id into prov from clinic_reception.providers p where p.workspace_id = ws and p.department = svc.department order by p.name limit 1;
  select l.id into loc from clinic_reception.locations l where l.workspace_id = ws and clinic_reception.consume_location_ok(ws, svc.department, l.id) order by l.name limit 1;
  begin
    -- a THROWAWAY item: an inventory item + lot with 5 units opened in the dental store's inventory location, mirrored on the reception
    -- side (linked item / lot, 'receipt' movement without a source so the bridge does not post it twice) — all rolled back
    insert into public.inventory_items(sku, name, category, base_unit, units_per_pack, markup_percent, current_sale_price, created_by)
      values ('ZZ-OP-' || left(gen_random_uuid()::text, 8), 'صنف تجربة عبوة مفتوحة — يتلغي', 'اختبار', 'عبوة', 1, 0, 0, sa) returning id into inv;
    insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, created_by)
      values (inv, 'ZZ-DRY', current_date + 365, 5, 10, sa) returning id into ilt;
    insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, reference_type, created_by)
      values (inv, (select inventory_location_id from clinic_reception.locations where id = loc), ilt, 'opening_balance', 5, 10, 'opening', sa);
    insert into clinic_reception.items(workspace_id, code, name, unit, markup, inventory_item_id)
      values (ws, 'ZZ-OP-' || left(gen_random_uuid()::text, 8), 'صنف تجربة عبوة مفتوحة — يتلغي', 'عبوة', 0, inv) returning id into it;
    insert into clinic_reception.lots(workspace_id, item_id, number, unit_cost, inventory_lot_id) values (ws, it, 'ZZ-DRY', 10, ilt) returning id into lt;
    insert into clinic_reception.movements(workspace_id, item_id, location_id, lot_id, kind, quantity, unit_cost, actor_id)
      values (ws, it, loc, lt, 'receipt', 5, 10, sa);
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (ws, 'ZZ-DRY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', sa) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, svc.id, now(), now() + interval '15 minutes', 'arrived', sa) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at)
      values (ws, ap, pt, 'open', sa, now()) returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      values (ws, vi, svc.id, prov, 0, jsonb_build_object('code', svc.code, 'name', 'تجربة', 'department', svc.department, 'bom', '[]'::jsonb), 'ordered', sa) returning id into o1;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      values (ws, vi, svc.id, prov, 0, jsonb_build_object('code', svc.code, 'name', 'تجربة', 'department', svc.department, 'bom', '[]'::jsonb), 'ordered', sa) returning id into o2;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      values (ws, vi, svc.id, prov, 0, jsonb_build_object('code', svc.code, 'name', 'تجربة', 'department', svc.department, 'bom', '[]'::jsonb), 'ordered', sa) returning id into o3;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into dp_res(chk, ok, detail) values ('00 fixture (throwaway patient / open visit / 3 dental orders; a throwaway item with 5 units in the dental store)',
    err is null and o3 is not null and ru is not null and su is not null and it is not null and loc is not null,
    coalesce(err, 'rx ' || left(coalesce(ru::text, '-'), 8) || ' su ' || left(coalesce(su::text, '-'), 8) || ' item ' || left(coalesce(it::text, '-'), 8) || ' loc ' || left(coalesce(loc::text, '-'), 8)));
  if o3 is null or ru is null or su is null or it is null or loc is null then return; end if;
  insert into dp_ctx values ('ws', ws), ('ru', ru), ('su', su), ('it', it), ('loc', loc), ('o1', o1), ('o2', o2), ('o3', o3);
  insert into dp_res(chk, ok, detail) values ('01 before: no open-pack function yet', to_regprocedure('public.clinic_reception_open_pack(uuid,text,jsonb)') is null, 'absent');
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_performer(uuid,text,jsonb)') is null or to_regprocedure('clinic_reception.performer_role_ok()') is null then
    raise exception 'طبّق «تنفيذ وتسجيل المستلزمات» (20261125210000) الأول'; end if;
  if to_regclass('clinic_reception.open_pack_items') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.open_pack_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.open_pack_saved_defs enable row level security;
revoke all on clinic_reception.open_pack_saved_defs from public, anon, authenticated;

create table clinic_reception.open_pack_items(
  workspace_id uuid not null references clinic_reception.workspaces(id),
  item_id uuid not null references clinic_reception.items(id),
  enabled boolean not null default true,
  small numeric(6,3) not null default 0.05 check (small > 0 and small <= 1),
  medium numeric(6,3) not null default 0.10 check (medium > 0 and medium <= 1),
  large numeric(6,3) not null default 0.20 check (large > 0 and large <= 1),
  updated_by uuid not null references public.admins(id), updated_at timestamptz not null default now(),
  primary key (workspace_id, item_id));
create table clinic_reception.open_packs(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  item_id uuid not null references clinic_reception.items(id),
  location_id uuid not null references clinic_reception.locations(id),
  opened_at timestamptz not null default now(), opened_by uuid not null references public.admins(id),
  used numeric(8,3) not null default 0 check (used >= 0 and used <= 1),
  closed_at timestamptz, closed_by uuid references public.admins(id),
  close_kind text check (close_kind in ('used_up', 'waste')), close_reason text,
  check ((closed_at is null) = (close_kind is null)));
create unique index open_packs_one_open on clinic_reception.open_packs(workspace_id, item_id, location_id) where closed_at is null;
create table clinic_reception.open_pack_uses(
  id uuid primary key default gen_random_uuid(),
  pack_id uuid not null references clinic_reception.open_packs(id),
  order_id uuid not null references clinic_reception.orders(id),
  quantity numeric(8,3) not null check (quantity > 0 and quantity <= 1),
  kind text not null check (kind in ('use', 'remainder')),
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now());
create index open_pack_uses_pack on clinic_reception.open_pack_uses(pack_id);
create index open_pack_uses_order on clinic_reception.open_pack_uses(order_id);
alter table clinic_reception.open_pack_items enable row level security;
alter table clinic_reception.open_packs enable row level security;
alter table clinic_reception.open_pack_uses enable row level security;
revoke all on clinic_reception.open_pack_items, clinic_reception.open_packs, clinic_reception.open_pack_uses from public, anon, authenticated;

create function clinic_reception.open_pack_editor() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('head_nursing') or public.has_role('super_admin') or public.has_role('general_manager')) $$;

-- what the nurse sees for an item: null when not counted by open pack
create function clinic_reception.open_pack_info(p_workspace uuid, p_item uuid) returns jsonb language sql stable security definer
set search_path = pg_catalog, public as $$
  select jsonb_build_object('small', k.small, 'medium', k.medium, 'large', k.large,
           'left', coalesce((select jsonb_object_agg(op.location_id::text, round(1 - op.used, 3)) from clinic_reception.open_packs op
                              where op.workspace_id = p_workspace and op.item_id = p_item and op.closed_at is null), '{}'::jsonb))
    from clinic_reception.open_pack_items k where k.workspace_id = p_workspace and k.item_id = p_item and k.enabled $$;

-- the open pack of an item in a store (opened when none)
create function clinic_reception.open_pack_current(p_workspace uuid, p_item uuid, p_location uuid) returns clinic_reception.open_packs
language plpgsql security definer set search_path = pg_catalog, public as $$
declare k clinic_reception.open_packs%rowtype;
begin
  select * into k from clinic_reception.open_packs where workspace_id = p_workspace and item_id = p_item and location_id = p_location and closed_at is null for update;
  if not found then
    insert into clinic_reception.open_packs(workspace_id, item_id, location_id, opened_by) values (p_workspace, p_item, p_location, public.my_admin_id()) returning * into k;
  end if;
  return k;
end $$;

-- turns the nurse's open-pack lines into real quantities (split across packs) and records the uses; other lines pass unchanged
create function clinic_reception.open_pack_apply(p_workspace uuid, p_location uuid, p_order uuid, p_mats jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare m jsonb; out jsonb := '[]'::jsonb; cfg clinic_reception.open_pack_items%rowtype; item uuid; want numeric; total numeric; take numeric;
        k clinic_reception.open_packs%rowtype; lvl text; fin boolean; me uuid := public.my_admin_id(); guard int;
begin
  if p_mats is null or jsonb_typeof(p_mats) <> 'array' then return p_mats; end if;
  for m in select x from jsonb_array_elements(p_mats) x loop
    item := null; begin item := nullif(m->>'item_id', '')::uuid; exception when invalid_text_representation then item := null; end;
    select * into cfg from clinic_reception.open_pack_items where workspace_id = p_workspace and item_id = item and enabled;
    if not found or not (m ? 'level' or m ? 'fraction' or m ? 'pack_finished') then out := out || jsonb_build_array(m); continue; end if;
    lvl := m->>'level'; fin := coalesce(nullif(m->>'pack_finished', '')::boolean, false);
    want := case lvl when 'small' then cfg.small when 'medium' then cfg.medium when 'large' then cfg.large
                     else round(nullif(m->>'fraction', '')::numeric, 3) end;
    if want is null and not fin then raise exception 'اختار الكمية (قليل / متوسط / كتير) للصنف اللي بالعبوة المفتوحة'; end if;
    if want is not null and (want < 0.01 or want > 1) then raise exception 'كمية العبوة المفتوحة من 0.01 لحد 1'; end if;
    if p_location is null then raise exception 'اختار المخزن اللي بتصرف منه'; end if;
    total := 0;
    k := clinic_reception.open_pack_current(p_workspace, item, p_location);
    if fin then  -- what is left goes to this patient, the pack closes, the next one opens
      take := round(1 - k.used, 3);
      if take > 0 then insert into clinic_reception.open_pack_uses(pack_id, order_id, quantity, kind, created_by) values (k.id, p_order, take, 'remainder', me);
        total := total + take; end if;
      update clinic_reception.open_packs set used = 1, closed_at = now(), closed_by = me, close_kind = 'used_up' where id = k.id;
      k := clinic_reception.open_pack_current(p_workspace, item, p_location);
    end if;
    want := coalesce(want, 0); guard := 0;
    while want > 0 loop  -- a portion bigger than what is left splits across packs
      guard := guard + 1; if guard > 3 then raise exception 'كمية العبوة المفتوحة غير منطقية'; end if;
      take := least(want, round(1 - k.used, 3));
      if take > 0 then
        insert into clinic_reception.open_pack_uses(pack_id, order_id, quantity, kind, created_by) values (k.id, p_order, take, 'use', me);
        update clinic_reception.open_packs set used = used + take where id = k.id returning * into k;
        total := total + take; want := want - take;
      end if;
      if k.used >= 1 then
        update clinic_reception.open_packs set closed_at = now(), closed_by = me, close_kind = 'used_up' where id = k.id;
        if want > 0 then k := clinic_reception.open_pack_current(p_workspace, item, p_location); end if;
      end if;
    end loop;
    out := out || jsonb_build_array((m - 'level' - 'fraction' - 'pack_finished') || jsonb_build_object('quantity', total));
    -- an open-pack portion is cost only (never an «extra» the patient pays): when the item is not in the service's components it is
    -- added to this order's snapshot as an included line of exactly that quantity, so the existing split keeps it at cost (5123)
    if total > 0 then
      update clinic_reception.orders o set snapshot = jsonb_set(o.snapshot, '{bom}', coalesce(o.snapshot->'bom', '[]'::jsonb) ||
               jsonb_build_array(jsonb_build_object('item_id', item, 'quantity', round(total / o.quantity, 3), 'included', true, 'open_pack', true)))
       where o.id = p_order and not exists (select 1 from jsonb_array_elements(coalesce(o.snapshot->'bom', '[]'::jsonb)) b where b->>'item_id' = item::text);
    end if;
  end loop;
  return out;
end $$;
revoke all on function clinic_reception.open_pack_editor(), clinic_reception.open_pack_info(uuid, uuid), clinic_reception.open_pack_current(uuid, uuid, uuid),
  clinic_reception.open_pack_apply(uuid, uuid, uuid, jsonb) from public, anon, authenticated;

-- in-place anchored patches on «تنفيذ وتسجيل المستلزمات» (old body saved)
do $$
declare d text; a1 text; b1 text; a2 text; b2 text; n int;
begin
  d := pg_get_functiondef('public.clinic_reception_performer(uuid,text,jsonb)'::regprocedure);
  insert into clinic_reception.open_pack_saved_defs values ('public.clinic_reception_performer(uuid,text,jsonb)', d);
  a1 := $a$'billable', i.patient_billable) order by i.name)$a$;
  b1 := $b$'billable', i.patient_billable, 'open_pack', clinic_reception.open_pack_info(p_workspace, i.id)) order by i.name)$b$;
  a2 := $a$    begin loc := nullif(p->>'location_id', '')::uuid; exception when invalid_text_representation then loc := null; end;
$a$;
  b2 := a2 || $b$    mats := clinic_reception.open_pack_apply(p_workspace, loc, o.id, mats);  -- «العبوة المفتوحة» (20261214120000)
$b$;
  n := (length(d) - length(replace(d, a1, ''))) / length(a1); if n <> 1 then raise exception 'performer anchor 1 found % times', n; end if;
  n := (length(d) - length(replace(d, a2, ''))) / length(a2); if n <> 1 then raise exception 'performer anchor 2 found % times', n; end if;
  execute replace(replace(d, a1, b1), a2, b2);
end $$;

create function public.clinic_reception_open_pack(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'); me uuid := public.my_admin_id(); it clinic_reception.items%rowtype; k clinic_reception.open_packs%rowtype;
        s numeric; md numeric; lg numeric; why text;
begin
  if p_action in ('items', 'set') then
    if not clinic_reception.open_pack_editor() then raise exception 'تعديل أصناف العبوة المفتوحة لرئيسة التمريض أو الإدارة' using errcode = '42501'; end if;
  else
    if not (clinic_reception.open_pack_editor() or clinic_reception.performer_role_ok()) then raise exception 'غير مسموح' using errcode = '42501'; end if;
  end if;
  if not exists (select 1 from clinic_reception.workspaces where id = p_workspace) then raise exception 'مساحة العمل غير موجودة'; end if;
  if p_action = 'items' then
    return coalesce((select jsonb_agg(jsonb_build_object('item_id', i.id, 'name', i.name, 'unit', i.unit, 'billable', i.patient_billable,
             'enabled', coalesce(opi.enabled, false), 'small', coalesce(opi.small, 0.05), 'medium', coalesce(opi.medium, 0.10), 'large', coalesce(opi.large, 0.20))
             order by coalesce(opi.enabled, false) desc, i.name)
      from clinic_reception.items i left join clinic_reception.open_pack_items opi on opi.workspace_id = i.workspace_id and opi.item_id = i.id
     where i.workspace_id = p_workspace), '[]'::jsonb);
  elsif p_action = 'set' then
    select * into it from clinic_reception.items where workspace_id = p_workspace and id = nullif(p->>'item_id', '')::uuid;
    if not found then raise exception 'الصنف مش موجود'; end if;
    if coalesce((p->>'enabled')::boolean, true) and it.patient_billable then
      raise exception 'الصنف ده بيتحاسب عليه المريض — شيل التحصيل الأول'; end if;
    s := coalesce(nullif(p->>'small', '')::numeric, 0.05); md := coalesce(nullif(p->>'medium', '')::numeric, 0.10); lg := coalesce(nullif(p->>'large', '')::numeric, 0.20);
    if not (s > 0 and s <= md and md <= lg and lg <= 1) then raise exception 'الكميات لازم قليل ≤ متوسط ≤ كتير، ومن 0.01 لحد 1'; end if;
    insert into clinic_reception.open_pack_items(workspace_id, item_id, enabled, small, medium, large, updated_by)
      values (p_workspace, it.id, coalesce((p->>'enabled')::boolean, true), s, md, lg, me)
      on conflict (workspace_id, item_id) do update set enabled = excluded.enabled, small = excluded.small, medium = excluded.medium,
        large = excluded.large, updated_by = me, updated_at = now();
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'open_pack_item_set', it.id, jsonb_build_object('enabled', coalesce((p->>'enabled')::boolean, true), 'small', s, 'medium', md, 'large', lg));
    return jsonb_build_object('item_id', it.id, 'enabled', coalesce((p->>'enabled')::boolean, true));
  elsif p_action = 'packs' then
    return coalesce((select jsonb_agg(jsonb_build_object('id', op.id, 'item', i.name, 'unit', i.unit, 'location', l.name, 'location_id', op.location_id,
             'item_id', op.item_id, 'opened_at', op.opened_at, 'opened_by', clinic_reception.admin_name(op.opened_by), 'used', op.used,
             'left', round(1 - op.used, 3), 'closed_at', op.closed_at, 'close_kind', op.close_kind, 'close_reason', op.close_reason,
             'patients', (select count(distinct u.order_id) from clinic_reception.open_pack_uses u where u.pack_id = op.id))
             order by op.closed_at is not null, op.closed_at desc nulls first, i.name)
      from (select * from clinic_reception.open_packs where workspace_id = p_workspace
             and (closed_at is null or closed_at > now() - interval '30 days') order by closed_at desc nulls first limit 200) op
      join clinic_reception.items i on i.id = op.item_id join clinic_reception.locations l on l.id = op.location_id), '[]'::jsonb);
  elsif p_action = 'close_waste' then
    why := nullif(btrim(coalesce(p->>'reason', '')), '');
    if why is null or length(why) < 3 then raise exception 'اكتب السبب (اتبهدلت / انتهت صلاحيتها …)'; end if;
    select * into k from clinic_reception.open_packs where workspace_id = p_workspace and id = nullif(p->>'pack_id', '')::uuid and closed_at is null for update;
    if not found then raise exception 'العبوة دي مش مفتوحة'; end if;
    update clinic_reception.open_packs set closed_at = now(), closed_by = me, close_kind = 'waste', close_reason = left(why, 300) where id = k.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'open_pack_waste', k.id, jsonb_build_object('item_id', k.item_id, 'location_id', k.location_id, 'left', round(1 - k.used, 3), 'reason', why));
    return jsonb_build_object('id', k.id, 'item_id', k.item_id, 'location_id', k.location_id, 'left', round(1 - k.used, 3));
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_open_pack(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_open_pack(uuid, text, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ws uuid; ru uuid; su uuid; it uuid; loc uuid; o1 uuid; o2 uuid; o3 uuid; r jsonb; s0 numeric; q numeric; pk uuid;
begin
  select v into ws from dp_ctx where k = 'ws'; select v into ru from dp_ctx where k = 'ru'; select v into su from dp_ctx where k = 'su';
  select v into it from dp_ctx where k = 'it'; select v into loc from dp_ctx where k = 'loc';
  select v into o1 from dp_ctx where k = 'o1'; select v into o2 from dp_ctx where k = 'o2'; select v into o3 from dp_ctx where k = 'o3';
  if o3 is null then return; end if;
  perform pg_temp.dp_as(su);
  r := pg_temp.dp_call('open_pack', ws, 'set', jsonb_build_object('item_id', it, 'small', 0.1, 'medium', 0.3, 'large', 0.5));
  insert into dp_res(chk, ok, detail) values ('02 super admin enables the item (0.1 / 0.3 / 0.5)', (r->>'enabled')::boolean, coalesce(r->>'error', r::text));
  r := pg_temp.dp_call('performer', ws, 'today', '{}');
  insert into dp_res(chk, ok, detail) values ('03 «تنفيذ وتسجيل المستلزمات» list carries the quick amounts',
    (select (x->'open_pack'->>'large')::numeric = 0.5 from jsonb_array_elements(r->'items') x where x->>'id' = it::text), coalesce(r->>'error', 'items'));
  r := pg_temp.dp_call('performer', ws, 'execute', jsonb_build_object('material_note', 'عبوة مفتوحة (تجربة)', 'order_id', o1, 'location_id', loc, 'materials', jsonb_build_array(jsonb_build_object('item_id', it, 'level', 'large'))));
  select coalesce(sum(-m.quantity), 0) into q from clinic_reception.movements m where m.source_id = o1 and m.item_id = it;
  insert into dp_res(chk, ok, detail) values ('04 «كتير» → 0.5 of a unit leaves the store at cost', r->>'error' is null and q = 0.5, coalesce(r->>'error', q::text));
  r := pg_temp.dp_call('performer', ws, 'execute', jsonb_build_object('material_note', 'عبوة مفتوحة (تجربة)', 'order_id', o2, 'location_id', loc, 'materials', jsonb_build_array(jsonb_build_object('item_id', it, 'fraction', 0.7))));
  insert into dp_res(chk, ok, detail) values ('05 0.7 > 0.5 left → split across two packs',
    r->>'error' is null and (select count(*) from clinic_reception.open_pack_uses where order_id = o2) = 2
    and (select count(*) from clinic_reception.open_packs where item_id = it and workspace_id = ws and close_kind = 'used_up') = 1, coalesce(r->>'error', 'split'));
  r := pg_temp.dp_call('performer', ws, 'execute', jsonb_build_object('material_note', 'عبوة مفتوحة (تجربة)', 'order_id', o3, 'location_id', loc, 'materials', jsonb_build_array(jsonb_build_object('item_id', it, 'pack_finished', true, 'level', 'small'))));
  select coalesce(sum(-m.quantity), 0) into q from clinic_reception.movements m where m.source_id = o3 and m.item_id = it;
  insert into dp_res(chk, ok, detail) values ('06 «العبوة خلصت» → remainder 0.8 for this patient + 0.1 from the next pack', r->>'error' is null and q = 0.9, coalesce(r->>'error', q::text));
  select round(coalesce(sum(-m.quantity), 0), 3) into q from clinic_reception.movements m where m.item_id = it and m.location_id = loc and m.source_id in (o1, o2, o3);
  insert into dp_res(chk, ok, detail) values ('07 exactly 2.1 left the store over the three', q = 2.1, q::text);
  select id into pk from clinic_reception.open_packs where workspace_id = ws and item_id = it and closed_at is null;
  r := pg_temp.dp_call('open_pack', ws, 'close_waste', jsonb_build_object('pack_id', pk, 'reason', 'تجربة — اتبهدلت'));
  insert into dp_res(chk, ok, detail) values ('08 «اتبهدلت» closes the open pack with a reason', r->>'error' is null and (r->>'left')::numeric = 0.9, coalesce(r->>'error', r::text));
  perform pg_temp.dp_as(ru);
  r := pg_temp.dp_call('open_pack', ws, 'set', jsonb_build_object('item_id', it));
  insert into dp_res(chk, ok, detail) values ('09 reception cannot edit the open-pack items', r->>'error' like '%لرئيسة التمريض%', coalesce(r->>'error', 'edited?!'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into dp_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 10, count(*) filter (where ok) || '/' || count(*) from dp_res;
select n, chk, ok, detail from dp_res order by n;
rollback;
