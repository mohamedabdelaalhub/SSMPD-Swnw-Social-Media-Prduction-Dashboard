-- «خامات التجميل» card for the doctor of the beauty sessions (owner 2026-12-09, docs/owner-decisions/02-work-and-accounts/
-- 2026-12-09-beauty-supplies-lenos.md). The session consumables (category «خامات التجميل», patient_billable = false, counted in ml)
-- show on the assigned doctor's personal home with what is left, and two buttons:
--   «قرب يخلص»  → one open «low_stock» inventory alert + one pending purchase request (inventory_requests) for 1 pack
--                 (units_per_pack) from the item's last supplier, at its last unit cost;
--   «خلص»       → the remaining balance is recorded as consumption («issue» stock movements, FEFO over every store holding it,
--                 in her name — the existing usage trigger posts 5123 ← 1131 at actual cost, exactly like «صرف داخلي»), then the same.
--   auto        → any stock movement that leaves one of these items BELOW minimum_quantity does the same (trigger, never blocks the
--                 movement).
--   Never twice: while an open low_stock alert / open purchase request for the item exists, nothing new is created.
--   Notices (only when a new request is created): the existing 🔔 bell (public.personal_home_inbox, same merge pattern as
--   20261205430000), wrapped ON TOP of the current chain — runs after 20261209200000 «تنبيه النظام» (#1315), whose
--   system-alert merge stays below and keeps working — of every active general manager (Shorouk) / financial manager / accountant by PRIMARY role.
-- Who may report: an admin listed in public.beauty_supply_doctors (seeded: Dr. Khuloud Shaltout 350078a9…), or inventory staff
-- (inventory_is_manager / manager of the central store). Nothing else: no price, invoice, payment, treasury or permission change,
-- no new financial right (the request is «pending» and goes through the normal inventory review and «فاتورة مورد»).
-- RPCs: public.beauty_supplies_card() (read) and public.beauty_supplies_report(item, 'low' | 'empty').
-- Rollback: supabase/rollbacks/20261209400000_beauty_supplies_card.rollback.sql
-- Live dry-run (rolled back): tests/beauty-supplies-card-live-rollback.sql — PGlite: tests/beauty-supplies-card-sql.cjs
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.beauty_supply_doctors') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.personal_home_inbox()') is null or to_regclass('public.personal_notice_reads') is null
     or to_regprocedure('public.inventory_allocate_at(uuid,uuid,numeric,boolean,uuid)') is null
     or to_regprocedure('public.inventory_location_can(uuid,text)') is null or to_regprocedure('public.inventory_is_manager()') is null
     or to_regprocedure('public.inventory_on_hand(uuid)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'inventory_items' and column_name = 'patient_billable')
     or not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'inventory_request_lines' and column_name = 'requested_unit_cost')
  then raise exception 'مكونات المخزن أو الإشعارات المطلوبة مش موجودة'; end if;
end $$;

-- ------------------------------------------------------------------------------------------------------------------ tables
create table public.beauty_supply_doctors (
  admin_id uuid primary key references public.admins(id) on delete cascade,
  added_at timestamptz not null default now());
insert into public.beauty_supply_doctors(admin_id)
  select id from public.admins where id = '350078a9-50c6-48cf-878b-b7bbc8d4f979';

create table public.beauty_supply_notices (
  id uuid primary key default gen_random_uuid(),
  recipient_admin_id uuid not null references public.admins(id) on delete cascade,
  item_id uuid not null references public.inventory_items(id),
  request_id uuid references public.inventory_requests(id),
  kind text not null check (kind in ('low', 'empty', 'auto')),
  message text not null,
  created_by uuid references public.admins(id),
  created_at timestamptz not null default now());
create index beauty_supply_notices_recipient on public.beauty_supply_notices(recipient_admin_id, created_at desc);
alter table public.beauty_supply_doctors enable row level security;
alter table public.beauty_supply_notices enable row level security;
revoke all on public.beauty_supply_doctors, public.beauty_supply_notices from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------------------------ helpers
create function clinic_finance.beauty_category() returns text language sql immutable as $$ select 'خامات التجميل'::text $$;

create function clinic_finance.beauty_is_doctor() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.beauty_supply_doctors d join public.admins a on a.id = d.admin_id
                  where d.admin_id = public.my_admin_id() and a.active)
$$;

create function clinic_finance.beauty_can_report() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.admins where id = public.my_admin_id() and active)
     and (clinic_finance.beauty_is_doctor() or public.inventory_is_manager()
          or public.inventory_location_can('00000000-0000-4000-8000-000000000001', 'manage'))
$$;

create function clinic_finance.beauty_item_ok(p_item uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.inventory_items i where i.id = p_item and i.active and not i.patient_billable
                  and i.category = clinic_finance.beauty_category())
$$;

-- the last supplier that delivered the item, with its unit cost (null when the item was never received)
create function clinic_finance.beauty_last_supplier(p_item uuid, out supplier text, out unit_cost numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select r.supplier_name, round(coalesce(l.requested_unit_cost, l.package_cost / nullif(i.units_per_pack, 0), 0), 4)
    from public.inventory_request_lines l
    join public.inventory_requests r on r.id = l.request_id
    join public.inventory_items i on i.id = l.item_id
   where l.item_id = p_item and r.request_type = 'purchase' and trim(r.supplier_name) <> '' and l.received_quantity > 0
     and exists (select 1 from public.inventory_suppliers s where s.name = trim(r.supplier_name) and s.active)
   order by r.requested_at desc, r.id
   limit 1
$$;

create function clinic_finance.beauty_open_request(p_item uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select r.id from public.inventory_requests r join public.inventory_request_lines l on l.request_id = r.id
   where l.item_id = p_item and r.request_type = 'purchase' and not r.staff_supply and r.status in ('pending', 'approved', 'partial')
   order by r.requested_at desc, r.id limit 1
$$;

-- alert + purchase request + notices, each at most once while open
create function clinic_finance.beauty_raise(p_item uuid, p_kind text, p_actor uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare it public.inventory_items%rowtype; req uuid; made_req boolean := false; made_alert boolean := false; sup text; uc numeric;
  who text; label text; left_ numeric; msg text;
begin
  perform pg_advisory_xact_lock(hashtextextended('beauty_supply:' || p_item::text, 0));
  select * into it from public.inventory_items where id = p_item;
  left_ := public.inventory_on_hand(p_item);
  select coalesce(name, '') into who from public.admins where id = p_actor;
  label := case p_kind when 'low' then 'قرب يخلص' when 'empty' then 'خلص' else 'نزل عن الحد الأدنى' end;
  if not exists (select 1 from public.inventory_alerts where item_id = p_item and alert_type = 'low_stock' and resolved_at is null) then
    insert into public.inventory_alerts(item_id, alert_type, message)
      values (p_item, 'low_stock', 'خامات التجميل — ' || label || ': ' || it.name || ' — باقي ' || left_ || ' ' || it.base_unit
                                   || coalesce(' — ' || nullif(who, ''), ''));
    made_alert := true;
  end if;
  req := clinic_finance.beauty_open_request(p_item);
  if req is null then
    select s.supplier, s.unit_cost into sup, uc from clinic_finance.beauty_last_supplier(p_item) s;
    if sup is not null and p_actor is not null then
      insert into public.inventory_requests(request_type, status, requester_id, supplier_name, note)
        values ('purchase', 'pending', p_actor, sup, 'خامات التجميل — ' || label || ' — ' || it.name || ' — ' || coalesce(nullif(who, ''), 'تلقائي'))
        returning id into req;
      insert into public.inventory_request_lines(request_id, item_id, quantity, package_cost, requested_unit_cost)
        values (req, p_item, it.units_per_pack, round(uc * it.units_per_pack, 2), uc);
      made_req := true;
      msg := 'خامات التجميل: ' || it.name || ' ' || label || ' (باقي ' || left_ || ' ' || it.base_unit || ')'
             || coalesce(' — ' || nullif(who, ''), '') || ' — اتعمل طلب شراء عبوة من ' || sup;
      insert into public.beauty_supply_notices(recipient_admin_id, item_id, request_id, kind, message, created_by)
        select a.id, p_item, req, p_kind, msg, p_actor from public.admins a
         where a.active and a.role in ('general_manager', 'financial_manager', 'accountant') and a.id is distinct from p_actor
           and coalesce(a.name, '') <> 'Admin Test';
    end if;
  end if;
  return jsonb_build_object('request_id', req, 'request_created', made_req, 'alert_created', made_alert, 'supplier', sup, 'remaining', left_);
end $$;

-- ------------------------------------------------------------------------------------------------------------------ RPCs
create function public.beauty_supplies_card() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if not clinic_finance.beauty_can_report() then return jsonb_build_object('allowed', false, 'doctor', false, 'items', '[]'::jsonb); end if;
  return jsonb_build_object('allowed', true, 'doctor', clinic_finance.beauty_is_doctor(), 'category', clinic_finance.beauty_category(),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'unit', i.base_unit, 'pack', i.units_per_pack,
                'pack_unit', i.pack_unit, 'minimum', i.minimum_quantity, 'remaining', public.inventory_on_hand(i.id),
                'supplier', (select s.supplier from clinic_finance.beauty_last_supplier(i.id) s),
                'request', (select jsonb_build_object('id', r.id, 'status', r.status) from public.inventory_requests r where r.id = clinic_finance.beauty_open_request(i.id)),
                'alert', exists (select 1 from public.inventory_alerts a where a.item_id = i.id and a.alert_type = 'low_stock' and a.resolved_at is null))
              order by i.name), '[]'::jsonb)
                from public.inventory_items i
               where i.active and not i.patient_billable and i.category = clinic_finance.beauty_category()));
end $$;

create function public.beauty_supplies_report(p_item uuid, p_action text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); who text; loc record; a record; used numeric := 0; res jsonb;
begin
  if me is null or not clinic_finance.beauty_can_report() then
    raise exception 'خامات التجميل للدكتورة المسؤولة أو مسؤول المخزن بس' using errcode = '42501';
  end if;
  if p_action is null or p_action not in ('low', 'empty') then raise exception 'إجراء غير معروف'; end if;
  if not clinic_finance.beauty_item_ok(p_item) then raise exception 'الصنف مش من خامات التجميل'; end if;
  perform pg_advisory_xact_lock(hashtextextended('beauty_supply:' || p_item::text, 0));
  perform set_config('beauty_supplies.reporting', 'on', true);
  if p_action = 'empty' then
    select coalesce(name, '') into who from public.admins where id = me;
    for loc in select m.location_id, sum(m.quantity_delta) q from public.inventory_movements m where m.item_id = p_item
                group by m.location_id having sum(m.quantity_delta) > 0 order by m.location_id loop
      for a in select * from public.inventory_allocate_at(loc.location_id, p_item, loc.q, true, null) loop
        insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, note, created_by)
          values (p_item, loc.location_id, a.lot_id, 'issue', -a.qty, a.unit_cost, 'خامات التجميل — خلص (استهلاك الجلسات) — ' || who, me);
        used := used + a.qty;
      end loop;
    end loop;
  end if;
  res := clinic_finance.beauty_raise(p_item, p_action, me);
  perform set_config('beauty_supplies.reporting', '', true);
  return res || jsonb_build_object('consumed', used, 'remaining', public.inventory_on_hand(p_item));
end $$;

-- ------------------------------------------------------------------------------------------------------------------ auto
create function clinic_finance.beauty_auto() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.quantity_delta >= 0 or coalesce(current_setting('beauty_supplies.reporting', true), '') = 'on' then return new; end if;
  begin
    if clinic_finance.beauty_item_ok(new.item_id)
       and public.inventory_on_hand(new.item_id) < (select minimum_quantity from public.inventory_items where id = new.item_id) then
      perform clinic_finance.beauty_raise(new.item_id, 'auto', coalesce(public.my_admin_id(), new.created_by));
    end if;
  exception when others then null;  -- a notice never blocks a stock movement
  end;
  return new;
end $$;
create trigger zz_beauty_supplies_auto after insert on public.inventory_movements for each row execute function clinic_finance.beauty_auto();

-- ------------------------------------------------------------------------------------------------------------------ the bell
create function clinic_finance.beauty_notices_feed() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); acc boolean; rd text[];
begin
  if me is null then return '[]'::jsonb; end if;
  acc := exists (select 1 from public.admins where id = me and role in ('financial_manager', 'accountant'));
  select coalesce(array_agg(notice_key), '{}') into rd from public.personal_notice_reads where admin_id = me and notice_key like 'bsn:%';
  return (select coalesce(jsonb_agg(jsonb_build_object('key', 'bsn:' || n.id,
            'type', case when acc then 'tab' else 'inventory_request' end,
            'id', case when acc then 'accounting' else n.request_id::text end,
            'at', n.created_at, 'native_read', false, 'message', n.message, 'read', ('bsn:' || n.id) = any(rd)) order by n.created_at desc), '[]'::jsonb)
            from (select * from public.beauty_supply_notices where recipient_admin_id = me and created_at > now() - interval '30 days'
                   order by created_at desc limit 30) n);
end $$;
create function clinic_finance.beauty_inbox_merge(base jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare extra jsonb; all_rows jsonb; unread integer;
begin
  begin extra := clinic_finance.beauty_notices_feed(); exception when others then return base; end;
  if base is null or jsonb_typeof(base->'notices') <> 'array' or extra is null or jsonb_array_length(extra) = 0 then return base; end if;
  with all_notices as (select value n from jsonb_array_elements(base->'notices') union all select value from jsonb_array_elements(extra)),
  latest as (select n from all_notices order by (n->>'at')::timestamptz desc limit 80)
  select coalesce(jsonb_agg(n order by (n->>'at')::timestamptz desc), '[]'), count(*) filter (where not coalesce((n->>'read')::boolean, false)) into all_rows, unread from latest;
  return base || jsonb_build_object('notices', all_rows, 'unread', unread,
    'limited', coalesce((base->>'limited')::boolean, false) or jsonb_array_length(base->'notices') + jsonb_array_length(extra) > 80);
end $$;
alter function public.personal_home_inbox() rename to home_inbox_before_beauty_supplies;
alter function public.home_inbox_before_beauty_supplies() set schema clinic_finance;
create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
  'select clinic_finance.beauty_inbox_merge(clinic_finance.home_inbox_before_beauty_supplies())';

revoke all on function clinic_finance.beauty_category(), clinic_finance.beauty_is_doctor(), clinic_finance.beauty_can_report(),
  clinic_finance.beauty_item_ok(uuid), clinic_finance.beauty_last_supplier(uuid), clinic_finance.beauty_open_request(uuid),
  clinic_finance.beauty_raise(uuid, text, uuid), clinic_finance.beauty_auto(), clinic_finance.beauty_notices_feed(),
  clinic_finance.beauty_inbox_merge(jsonb), clinic_finance.home_inbox_before_beauty_supplies() from public, anon, authenticated;
revoke all on function public.beauty_supplies_card(), public.beauty_supplies_report(uuid, text), public.personal_home_inbox() from public, anon;
grant execute on function public.beauty_supplies_card(), public.beauty_supplies_report(uuid, text), public.personal_home_inbox() to authenticated;
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    execute 'alter publication supabase_realtime add table public.beauty_supply_notices';
  end if;
end $$;
notify pgrst, 'reload schema';

commit;
