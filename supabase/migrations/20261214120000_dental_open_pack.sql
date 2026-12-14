-- «العبوة المفتوحة» — dental (and any section) consumption recorded by hand by the nurse per visit (owner 2026-12-13 via main chat 9:
-- «الممرضة تسجّل الاستهلاك بإيدها في كل زيارة», store-level packs first; design sent and kept by main).
--   * clinic_reception.open_pack_items — DATA TABLE: which items are counted «بالعبوة المفتوحة» and the three quick amounts
--     (قليل / متوسط / كتير, default 0.05 / 0.10 / 0.20 of one unit). Edited by head nursing / super admin / general manager
--     (same editors as the vitals kit) through public.clinic_reception_open_pack('set'). Starts EMPTY. A patient-billable item is refused.
--   * clinic_reception.open_packs — ONE open pack per item + store (store level): opened at / by, used so far, closed at / by / how.
--   * clinic_reception.open_pack_uses — every portion taken from a pack for an order (kind 'use' or 'remainder').
--   * «تنفيذ وتسجيل المستلزمات» (public.clinic_reception_performer, 20261125210000) — two anchored in-place patches (old body saved):
--       'today'   : every item carries open_pack = {small, medium, large, left[location]} when enabled;
--       'execute' : material lines of enabled items may send level ('small'|'medium'|'large') or a fraction (0.01..1) and
--                   pack_finished. clinic_reception.open_pack_apply turns them into the real quantity BEFORE the existing checks:
--                   - a portion bigger than what is left in the open pack takes the rest of it, closes it, opens the next one and
--                     takes the remainder from it (split across both packs);
--                   - pack_finished: what is left in the open pack is recorded for THIS patient, the pack closes, the next one opens
--                     and the chosen amount comes from it.
--                   The stock / cost then move through the EXISTING execute ('included' movements at cost, fractional quantity) —
--                   no new journal kind, no billing change. Over a pack's life exactly 1 unit leaves the store. A portion of an item
--                   that is not in the service's components is added to THAT order's snapshot as an included line of the same
--                   quantity (flag open_pack), so it is never treated as an «extra» the patient pays.
--   * public.clinic_reception_open_pack(ws, action, payload): 'items' (editor list) · 'set' · 'packs' (open + last closed, read) ·
--     'close_waste' (closes an open pack as «اتبهدلت / انتهت» with a reason; the remainder is then recorded by the nurse through the
--     EXISTING inventory «تسجيل هالك» window — waste is not a reception command; this only closes the pack and logs who / why).
-- Nothing removed. Rollback: supabase/rollbacks/20261214120000_dental_open_pack.rollback.sql — Live dry-run: tests/dental-open-pack-live-rollback.sql
begin;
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
commit;
