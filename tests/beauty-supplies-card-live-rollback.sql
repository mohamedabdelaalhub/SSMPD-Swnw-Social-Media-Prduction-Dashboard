-- Live dry-run for 20261209400000_beauty_supplies_card.sql («خامات التجميل» on the doctor's home). ONE transaction ending in ROLLBACK,
-- run as postgres BEFORE the migration is live and AFTER 20261209200000 (#1315 «تنبيه النظام», which wraps the bell first). Nothing is kept: no item, request, alert, notice, movement or ledger line survives.
-- The migration body is copied verbatim between the markers (tests/beauty-supplies-card-sql.cjs checks it).
-- Real accounts: Dr. Khuloud Shaltout (350078a9…, sono_doctor, seeded by the migration), a plain reception account (no access,
-- docs/LIVE-TESTS.md snippet), the general manager (Shorouk) and the financial manager (first active of each primary role).
-- Fixture (inside this transaction only): a test supplier, two test items in «خامات التجميل» (ml, 250 / pack, min 50, not billable)
-- received through the real «فاتورة مورد مباشرة» RPC as a super admin (1 pack each, 0 cost so no posting).
-- Expected: every row of the final SELECT ok = true, and all_ok = true.
begin;
create temp table bsc_res(n serial, step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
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
-- <<< body <<<
do $t$
declare
  dr constant uuid := '350078a9-50c6-48cf-878b-b7bbc8d4f979';
  central constant uuid := '00000000-0000-4000-8000-000000000001';
  dr_uid uuid; rec_admin uuid; rec_uid uuid; sa uuid; sa_uid uuid; gm uuid; gm_uid uuid; fm uuid; fm_uid uuid;
  sup uuid; i1 uuid; i2 uuid; c jsonb; r1 jsonb; r2 jsonb; r3 jsonb; inbox jsonb; n int; sname text := 'bsc-live-' || substr(md5(random()::text), 1, 8);
begin
  select user_id into dr_uid from public.admins where id = dr and active;
  if dr_uid is null then raise exception 'Dr. Khuloud account not active / not signed in'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  select id, user_id into sa, sa_uid from public.admins where active and role = 'super_admin' and user_id is not null and coalesce(name, '') <> 'Admin Test' order by created_at, id limit 1;
  select id, user_id into gm, gm_uid from public.admins where active and role = 'general_manager' and user_id is not null order by created_at, id limit 1;
  select id, user_id into fm, fm_uid from public.admins where active and role = 'financial_manager' and user_id is not null order by created_at, id limit 1;

  -- fixture as the super admin through the screens' RPCs
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa_uid::text, true);
  sup := public.inventory_save_catalog(central, 'supplier', jsonb_build_object('p_id', null, 'p_name', sname, 'p_phone', '', 'p_notes', 'live test', 'p_active', true));
  i1 := public.inventory_save_catalog(central, 'item', jsonb_build_object('p_id', null, 'p_sku', '', 'p_name', sname || ' جل', 'p_category', 'خامات التجميل',
          'p_base_unit', 'ml', 'p_pack_unit', 'عبوة', 'p_units_per_pack', 250, 'p_minimum', 50, 'p_markup', 0, 'p_sale_price', 0, 'p_use_standard_markup', false));
  i2 := public.inventory_save_catalog(central, 'item', jsonb_build_object('p_id', null, 'p_sku', '', 'p_name', sname || ' محلول', 'p_category', 'خامات التجميل',
          'p_base_unit', 'ml', 'p_pack_unit', 'عبوة', 'p_units_per_pack', 250, 'p_minimum', 50, 'p_markup', 0, 'p_sale_price', 0, 'p_use_standard_markup', false));
  perform public.inventory_direct_invoice('save', jsonb_build_object('supplier_id', sup, 'location_id', central, 'reference', sname,
    'invoice_date', (now() at time zone 'Africa/Cairo')::date, 'document_url', '', 'token', gen_random_uuid(),
    'lines', jsonb_build_array(jsonb_build_object('item_id', i1, 'quantity', 250, 'package_cost', 0), jsonb_build_object('item_id', i2, 'quantity', 250, 'package_cost', 0))));

  -- 1. reception (no access): card empty, report refused
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin
    c := public.beauty_supplies_card();
    insert into bsc_res(step, ok, detail) values ('reception: card hidden', (c->>'allowed')::boolean = false and jsonb_array_length(c->'items') = 0, c::text);
  exception when others then insert into bsc_res(step, ok, detail) values ('reception: card hidden', false, sqlerrm); end;
  begin
    perform public.beauty_supplies_report(i1, 'low');
    insert into bsc_res(step, ok, detail) values ('reception: report refused', false, 'FAIL: allowed');
  exception when others then insert into bsc_res(step, ok, detail) values ('reception: report refused', sqlstate = '42501', sqlstate || ' ' || sqlerrm); end;

  -- 2. Dr. Khuloud: card
  perform set_config('request.jwt.claims', jsonb_build_object('sub', dr_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', dr_uid::text, true);
  begin
    c := public.beauty_supplies_card();
    select count(*) into n from jsonb_array_elements(c->'items') z where (z->>'id')::uuid in (i1, i2) and (z->>'remaining')::numeric = 250 and z->>'supplier' = sname;
    insert into bsc_res(step, ok, detail) values ('doctor: card lists the items with 250 ml and the supplier', (c->>'doctor')::boolean and n = 2, 'items ' || jsonb_array_length(c->'items') || ', matched ' || n);
  exception when others then insert into bsc_res(step, ok, detail) values ('doctor: card lists the items with 250 ml and the supplier', false, sqlerrm); end;

  -- 3. «قرب يخلص»
  begin
    r1 := public.beauty_supplies_report(i1, 'low');
    select count(*) into n from public.inventory_requests r join public.inventory_request_lines l on l.request_id = r.id
     where r.id = (r1->>'request_id')::uuid and r.status = 'pending' and r.requester_id = dr and r.supplier_name = sname and l.item_id = i1 and l.quantity = 250;
    insert into bsc_res(step, ok, detail) values ('doctor: low → 1-pack pending request from the last supplier + alert', n = 1 and (r1->>'alert_created')::boolean, r1::text);
    select count(*) into n from public.beauty_supply_notices where request_id = (r1->>'request_id')::uuid and recipient_admin_id in (gm, fm);
    insert into bsc_res(step, ok, detail) values ('notices to the GM (Shorouk) and the FM', n = 2, n || ' of 2');
    r2 := public.beauty_supplies_report(i1, 'low');
    select count(*) into n from public.inventory_requests r join public.inventory_request_lines l on l.request_id = r.id where l.item_id = i1 and r.status = 'pending';
    insert into bsc_res(step, ok, detail) values ('doctor: low again → nothing new', r2->>'request_id' = r1->>'request_id' and not (r2->>'request_created')::boolean and n = 1, r2::text);
  exception when others then insert into bsc_res(step, ok, detail) values ('doctor: low', false, sqlerrm); end;

  -- 4. «خلص»
  begin
    r3 := public.beauty_supplies_report(i1, 'empty');
    select count(*) into n from public.inventory_movements where item_id = i1 and movement_type = 'issue' and created_by = dr and quantity_delta = -250;
    insert into bsc_res(step, ok, detail) values ('doctor: empty → 250 ml consumed in her name, same request',
      n = 1 and (r3->>'consumed')::numeric = 250 and public.inventory_on_hand(i1) = 0 and r3->>'request_id' = r1->>'request_id', r3::text);
  exception when others then insert into bsc_res(step, ok, detail) values ('doctor: empty', false, sqlerrm); end;

  -- 5. auto below minimum, once (store issue by the super admin)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa_uid::text, true);
  begin
    perform public.inventory_consume_at(central, i2, 210, 'issue', 'live test');
    perform public.inventory_consume_at(central, i2, 10, 'issue', 'live test');
    select count(*) into n from public.inventory_requests r join public.inventory_request_lines l on l.request_id = r.id where l.item_id = i2 and r.status = 'pending';
    insert into bsc_res(step, ok, detail) values ('auto: below 50 ml → one request, not two', n = 1, n || ' pending');
  exception when others then insert into bsc_res(step, ok, detail) values ('auto: below 50 ml', false, sqlerrm); end;

  -- 6. the bell of the FM and the GM
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', fm_uid::text, true);
    inbox := public.personal_home_inbox();
    select count(*) into n from jsonb_array_elements(inbox->'notices') z where z->>'key' like 'bsn:%' and z->>'type' = 'tab';
    insert into bsc_res(step, ok, detail) values ('FM bell shows the notice (→ accounting)', n >= 1, n::text);
    perform public.personal_home_read(array(select z->>'key' from jsonb_array_elements(inbox->'notices') z where z->>'key' like 'bsn:%'));
    select count(*) into n from jsonb_array_elements(public.personal_home_inbox()->'notices') z where z->>'key' like 'bsn:%' and not (z->>'read')::boolean;
    insert into bsc_res(step, ok, detail) values ('FM marks it read', n = 0, n::text);
    -- #1315 «تنبيه النظام» (20261209200000) is under our wrap: a system alert for the FM must still reach the bell
    insert into public.system_alert_notices(recipient_admin_id, kind, message) values (fm, 'bridge_reminder', 'bsc live test — system alert');
    select count(*) into n from jsonb_array_elements(public.personal_home_inbox()->'notices') z where z->>'key' like 'sys:%' and z->>'type' = 'sys_alert';
    insert into bsc_res(step, ok, detail) values ('FM bell still shows system alerts (#1315) under the beauty wrap', n >= 1, n::text);
    perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', gm_uid::text, true);
    select count(*) into n from jsonb_array_elements(public.personal_home_inbox()->'notices') z where z->>'key' like 'bsn:%' and z->>'type' = 'inventory_request';
    insert into bsc_res(step, ok, detail) values ('GM (Shorouk) bell shows the notice (→ request)', n >= 1, n::text);
  exception when others then insert into bsc_res(step, ok, detail) values ('bell', false, sqlerrm); end;

  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end $t$;
select n, step, ok, left(detail, 300) detail from bsc_res order by n;
select bool_and(ok) as all_ok, count(*) as checks from bsc_res;
rollback;
