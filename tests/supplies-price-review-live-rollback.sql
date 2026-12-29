-- Live dry-run of 20261228180000_supplies_price_review — ONE transaction ending in ROLLBACK: nothing kept. As postgres, with
-- THROWAWAY actors (gm general_manager, fm financial_manager, rc reception; auth.users rows first), a THROWAWAY supplier and
-- THROWAWAY items. Prints chk / ok only: no real names, no real money.
-- 01 a purchase keeps the price of a priced supply and queues it · 02 the list proposes the tier percentage · 03 reception refused ·
-- 04 the financial manager approves: price written with history · 05 same cost again: not queued · 06 higher cost: queued, price
-- kept · 07 a supply with no price stays 0 until approved · 08 a medicine behaves as before and is not queued.
begin;
set local statement_timeout = '120s';
create temp table sp_res(n serial, chk text, ok boolean) on commit drop;
create temp table sp_ctx(k text primary key, v uuid) on commit drop;
-- >>> migration body (verbatim)
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.supply_price_reviews') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.inventory_set_fixed_price(uuid,numeric)') is null or to_regprocedure('clinic_prices.round_unit(numeric)') is null
     or to_regprocedure('clinic_finance.supplier_receive_base(uuid,jsonb,text)') is null then
    raise exception 'طبّق «سعر بيع ثابت» والتقريب وحسابات الموردين الأول'; end if;
end $$;

create table clinic_finance.supply_price_tiers(
  min_cost numeric(14,2) primary key check (min_cost >= 0),
  percent numeric(8,3) not null check (percent between 0 and 1000)
);
insert into clinic_finance.supply_price_tiers(min_cost, percent) values (0, 150), (5, 100), (50, 75), (200, 40);
alter table clinic_finance.supply_price_tiers enable row level security;
revoke all on clinic_finance.supply_price_tiers from public, anon, authenticated;

create table clinic_finance.supply_price_reviews(
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.inventory_items(id),
  unit_cost numeric(14,4) not null check (unit_cost > 0),
  quantity numeric(14,3) not null check (quantity > 0),
  held_price numeric(14,2) not null,
  per_big numeric(14,3) check (per_big is null or per_big >= 1),   -- small units in one big unit (box), as typed at purchase
  status text not null default 'pending' check (status in ('pending', 'approved')),
  created_by uuid references public.admins(id),
  created_at timestamptz not null default now(),
  mode text check (mode in ('percent', 'fixed')),
  percent numeric(8,3),
  price numeric(14,2),
  approved_cost numeric(14,4),
  approved_by uuid references public.admins(id),
  approved_at timestamptz
);
create unique index supply_price_review_pending on clinic_finance.supply_price_reviews(item_id) where status = 'pending';
create index supply_price_review_item on clinic_finance.supply_price_reviews(item_id, approved_at desc);
alter table clinic_finance.supply_price_reviews enable row level security;
revoke all on clinic_finance.supply_price_reviews from public, anon, authenticated;

-- hold the current price and put the item in the queue
create function clinic_finance.supply_price_hold(p_item uuid, p_cost numeric, p_qty numeric) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare i public.inventory_items%rowtype; last_cost numeric;
begin
  if p_cost is null or p_cost <= 0 or p_qty is null or p_qty <= 0 then return; end if;
  select * into i from public.inventory_items where id = p_item for update;
  if not found or i.pricing_kind not in ('supply', 'fixed') or i.max_sale_price is not null then return; end if;
  if i.pricing_kind = 'fixed' then
    select r.approved_cost into last_cost from clinic_finance.supply_price_reviews r
      where r.item_id = i.id and r.status = 'approved' order by r.approved_at desc limit 1;
    -- already approved at this cost: nothing to review again
    if i.current_sale_price > 0 and last_cost is not null and round(p_cost, 4) <= last_cost then return; end if;
  else
    perform set_config('inventory.fixed_price_change', '1', true);
    update public.inventory_items set pricing_kind = 'fixed', fixed_sale_price = i.current_sale_price, updated_at = now() where id = i.id;
    perform set_config('inventory.fixed_price_change', '', true);
  end if;
  insert into clinic_finance.supply_price_reviews as r (item_id, unit_cost, quantity, held_price, created_by)
    values (i.id, round(p_cost, 4), p_qty, i.current_sale_price, public.my_admin_id())
    on conflict (item_id) where status = 'pending'
    do update set per_big = null, unit_cost = excluded.unit_cost, quantity = r.quantity + excluded.quantity, created_by = excluded.created_by, created_at = now();
end $$;
revoke all on function clinic_finance.supply_price_hold(uuid, numeric, numeric) from public, anon, authenticated;

-- 1) supplier receipt: hold BEFORE the shared receiving path recomputes the price
do $$ declare d text; a constant text := 'raise exception ''راجع تكلفة العبوة''; end if;';
begin
  d := pg_get_functiondef('clinic_finance.supplier_receive_base(uuid,jsonb,text)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في الاستلام اتغيّرت (md5 %)', md5(d); end if;
  execute replace(d, a, a || E'\n  perform clinic_finance.supply_price_hold(ln.item_id, cost, q);');
end $$;

-- 2) urgent pharmacy purchase: hold before clinic_reception.sync_stock sees the new batch
create function clinic_finance.supply_price_hold_movement() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform clinic_finance.supply_price_hold(new.item_id, new.unit_cost, new.quantity_delta);
  return null;
end $$;
revoke all on function clinic_finance.supply_price_hold_movement() from public, anon, authenticated;
create trigger supply_price_hold_pharmacy after insert on public.inventory_movements
  for each row when (new.movement_type = 'receipt' and new.reference_type = 'pharmacy_purchase')
  execute function clinic_finance.supply_price_hold_movement();

-- the existing setter also accepts a call coming from an approval (the flag is only set inside supply_price_review)
do $$ declare d text; a constant text := 'public.inventory_location_can(''00000000-0000-4000-8000-000000000001'', ''manage'')) then';
begin
  d := pg_get_functiondef('public.inventory_set_fixed_price(uuid,numeric)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'فحص صلاحية السعر الثابت اتغيّر (md5 %)', md5(d); end if;
  execute replace(d, a, 'public.inventory_location_can(''00000000-0000-4000-8000-000000000001'', ''manage'') or coalesce(current_setting(''inventory.price_review_approval'', true), '''') = ''1'') then');
end $$;

create function clinic_finance.supply_price_is_dental(p_item uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists(select 1 from public.inventory_items i where i.id = p_item and i.category like '%أسنان%')
      or exists(select 1 from public.inventory_movements m join public.inventory_locations l on l.id = m.location_id
                 where m.item_id = p_item and m.movement_type = 'receipt' and l.is_main and l.name like '%أسنان%');
$$;
revoke all on function clinic_finance.supply_price_is_dental(uuid) from public, anon, authenticated;

create function public.supply_price_review(p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); x jsonb; r clinic_finance.supply_price_reviews%rowtype; i public.inventory_items%rowtype;
  base numeric; v_price numeric; v_pct numeric; v_mode text; done int := 0;
begin
  -- the person who recorded the purchase adds how many small units the big one holds (same permission as the purchase)
  if p_action = 'pack' then
    if me is null or not public.inventory_location_can('00000000-0000-4000-8000-000000000001', 'manage') then
      raise exception 'تسجيل الشراء لمسؤول المخزن الرئيسي' using errcode = '42501';
    end if;
    update clinic_finance.supply_price_reviews set per_big = (p_payload->>'per_big')::numeric
     where item_id = (p_payload->>'item_id')::uuid and status = 'pending' and created_by = me;
    return jsonb_build_object('saved', found);
  end if;

  if me is null or not (public.inventory_is_manager() or public.has_role('financial_manager')) then
    raise exception 'اعتماد سعر البيع للمدير العام أو المدير المالي' using errcode = '42501';
  end if;

  if p_action = 'count' then
    return jsonb_build_object('count', (select count(*) from clinic_finance.supply_price_reviews q join public.inventory_items it on it.id = q.item_id
             where q.status = 'pending' and it.active and it.pricing_kind = 'fixed' and it.max_sale_price is null));
  end if;

  if p_action = 'list' then
    return (select coalesce(jsonb_agg(to_jsonb(y) order by y.created_at, y.name), '[]') from (
      select s.id, s.item_id, s.name, s.unit, s.units_per_pack, s.per_big, s.quantity, s.created_at, s.by_name, s.current_price, s.cost, s.last_cost, s.dental,
             s.percent, case when s.percent is not null then clinic_prices.round_unit(round(s.cost * (1 + s.percent / 100), 2)) end suggested_price
        from (
          select q.id, it.id item_id, it.name, it.base_unit unit, it.units_per_pack, q.per_big, q.quantity, q.created_at, a.name by_name,
                 it.current_sale_price current_price, q.unit_cost last_cost, c.cost, d.dental,
                 case when d.dental then nullif(it.markup_percent, 0)
                      else (select t.percent from clinic_finance.supply_price_tiers t where t.min_cost <= c.cost order by t.min_cost desc limit 1) end percent
            from clinic_finance.supply_price_reviews q
            join public.inventory_items it on it.id = q.item_id
            left join public.admins a on a.id = q.created_by
            cross join lateral (select greatest(q.unit_cost, coalesce(clinic_finance.inventory_highest_purchase(it.id), 0)) cost) c
            cross join lateral (select clinic_finance.supply_price_is_dental(it.id) dental) d
           where q.status = 'pending' and it.active and it.pricing_kind = 'fixed' and it.max_sale_price is null) s) y);
  end if;

  if p_action <> 'approve' then raise exception 'إجراء غير معروف'; end if;
  if jsonb_typeof(p_payload->'items') is distinct from 'array' or jsonb_array_length(p_payload->'items') not between 1 and 100 then
    raise exception 'اختار الأصناف';
  end if;
  for x in select e from jsonb_array_elements(p_payload->'items') e order by e->>'id' loop
    select * into r from clinic_finance.supply_price_reviews where id = nullif(x->>'id', '')::uuid for update;
    if not found or r.status <> 'pending' then raise exception 'الصنف اتعتمد قبل كده — حدّث الشاشة'; end if;
    select * into i from public.inventory_items where id = r.item_id and active for update;
    if not found or i.pricing_kind <> 'fixed' or i.max_sale_price is not null then raise exception 'تسعير الصنف اتغيّر — حدّث الشاشة'; end if;
    base := greatest(r.unit_cost, coalesce(clinic_finance.inventory_highest_purchase(i.id), 0));
    if round((x->>'cost')::numeric, 4) is distinct from round(base, 4) then raise exception 'سعر شراء «%» اتغيّر — حدّث الشاشة', i.name; end if;
    v_mode := x->>'mode'; v_pct := null;
    if v_mode = 'percent' then
      v_pct := (x->>'percent')::numeric;
      if v_pct is null or v_pct::text in ('NaN', 'Infinity', '-Infinity') or v_pct < 0 or v_pct > 1000 then raise exception 'اكتب نسبة «%»', i.name; end if;
      v_price := clinic_prices.round_unit(round(base * (1 + v_pct / 100), 2));
    elsif v_mode = 'fixed' then
      v_price := (x->>'price')::numeric;
      if v_price is null or v_price::text in ('NaN', 'Infinity', '-Infinity') or v_price <> round(v_price, 2) then raise exception 'اكتب سعر بيع «%»', i.name; end if;
      v_price := clinic_prices.round_unit(v_price);
    else raise exception 'اختار نسبة أو سعر ثابت';
    end if;
    if v_price <= 0 or v_price > 1000000 then raise exception 'سعر البيع لازم يكون أكبر من صفر «%»', i.name; end if;
    perform set_config('inventory.price_review_approval', '1', true);
    perform public.inventory_set_fixed_price(i.id, v_price);
    perform set_config('inventory.price_review_approval', '', true);
    update clinic_finance.supply_price_reviews set status = 'approved', mode = v_mode, percent = v_pct, price = v_price,
      approved_cost = round(base, 4), approved_by = me, approved_at = now() where id = r.id;
    done := done + 1;
  end loop;
  return jsonb_build_object('approved', done);
end $$;
revoke all on function public.supply_price_review(text, jsonb) from public, anon;
grant execute on function public.supply_price_review(text, jsonb) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< migration body
do $t$
declare u uuid; a uuid; k text; sup text := 'تجربة (rollback) ' || gen_random_uuid()::text; s uuid;
  sy uuid; nw uuid; md uuid; r jsonb; rev jsonb; p numeric; n int; st text := 'sp-' || left(gen_random_uuid()::text, 8);
  central constant uuid := '00000000-0000-4000-8000-000000000001';
begin
  foreach k in array array['gm', 'fm', 'rc'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (u, 'authenticated', 'authenticated', st || '-' || k || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (u, st || '-' || k || '@invalid.test', 'تجربة (rollback) ' || k,
              case k when 'gm' then 'general_manager' when 'fm' then 'financial_manager' else 'reception' end, true) returning id into a;
    insert into sp_ctx values (k, u), (k || '_a', a);
  end loop;
  insert into public.inventory_suppliers(name, created_by) values (sup, (select v from sp_ctx where sp_ctx.k = 'gm_a')) returning id into s;
  insert into public.inventory_items(name, category, base_unit, units_per_pack, markup_percent, current_sale_price, created_by)
    values (st || ' priced', 'تجربة (rollback)', 'قطعة', 100, 35, 5, (select v from sp_ctx where sp_ctx.k = 'gm_a')) returning id into sy;
  insert into public.inventory_items(name, category, base_unit, units_per_pack, markup_percent, current_sale_price, created_by)
    values (st || ' new', 'تجربة (rollback)', 'قطعة', 1, 35, 0, (select v from sp_ctx where sp_ctx.k = 'gm_a')) returning id into nw;
  insert into public.inventory_items(name, category, base_unit, units_per_pack, markup_percent, current_sale_price, pricing_kind, created_by)
    values (st || ' medicine', 'تجربة (rollback)', 'أمبول', 1, 0, 30, 'medicine', (select v from sp_ctx where sp_ctx.k = 'gm_a')) returning id into md;

  perform set_config('request.jwt.claim.sub', (select v::text from sp_ctx where sp_ctx.k = 'gm'), true);
  perform set_config('request.jwt.claims', json_build_object('sub', (select v from sp_ctx where sp_ctx.k = 'gm'), 'role', 'authenticated')::text, true);
  perform public.inventory_direct_invoice('save', jsonb_build_object('supplier_id', s, 'location_id', central, 'reference', st || '-1',
    'invoice_date', (now() at time zone 'Africa/Cairo')::date, 'token', gen_random_uuid(), 'lines', jsonb_build_array(
      jsonb_build_object('item_id', sy, 'quantity', 500, 'package_cost', 240),
      jsonb_build_object('item_id', nw, 'quantity', 4, 'package_cost', 260),
      jsonb_build_object('item_id', md, 'quantity', 10, 'package_cost', 38))));
  select current_sale_price into p from public.inventory_items where id = sy;
  insert into sp_res(chk, ok) values ('01 priced supply keeps 5 and is queued', p = 5 and exists(select 1 from clinic_finance.supply_price_reviews q where q.item_id = sy and q.status = 'pending' and q.unit_cost = 2.4));
  insert into sp_res(chk, ok) values ('07 unpriced supply stays 0', (select current_sale_price = 0 from public.inventory_items where id = nw));
  insert into sp_res(chk, ok) values ('08 medicine as before, not queued', (select current_sale_price = 38 from public.inventory_items where id = md)
    and not exists(select 1 from clinic_finance.supply_price_reviews q where q.item_id = md));
  r := public.supply_price_review('list');
  select e into rev from jsonb_array_elements(r) e where e->>'item_id' = sy::text;
  insert into sp_res(chk, ok) values ('02 proposed 150% = 6', (rev->>'percent')::numeric = 150 and (rev->>'suggested_price')::numeric = 6);

  perform set_config('request.jwt.claim.sub', (select v::text from sp_ctx where sp_ctx.k = 'rc'), true);
  perform set_config('request.jwt.claims', json_build_object('sub', (select v from sp_ctx where sp_ctx.k = 'rc'), 'role', 'authenticated')::text, true);
  begin
    perform public.supply_price_review('list'); insert into sp_res(chk, ok) values ('03 reception refused', false);
  exception when insufficient_privilege then insert into sp_res(chk, ok) values ('03 reception refused', true); end;

  perform set_config('request.jwt.claim.sub', (select v::text from sp_ctx where sp_ctx.k = 'fm'), true);
  perform set_config('request.jwt.claims', json_build_object('sub', (select v from sp_ctx where sp_ctx.k = 'fm'), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := public.supply_price_review('approve', jsonb_build_object('items', jsonb_build_array(
    jsonb_build_object('id', rev->>'id', 'mode', 'percent', 'percent', 150, 'cost', rev->>'cost'))));
  execute 'reset role';
  insert into sp_res(chk, ok) values ('04 approved: 6 with history', (select current_sale_price = 6 and fixed_sale_price = 6 from public.inventory_items where id = sy)
    and exists(select 1 from public.inventory_price_history h where h.item_id = sy and h.new_price = 6));

  perform set_config('request.jwt.claim.sub', (select v::text from sp_ctx where sp_ctx.k = 'gm'), true);
  perform set_config('request.jwt.claims', json_build_object('sub', (select v from sp_ctx where sp_ctx.k = 'gm'), 'role', 'authenticated')::text, true);
  foreach n in array array[240, 300] loop
    perform public.inventory_direct_invoice('save', jsonb_build_object('supplier_id', s, 'location_id', central, 'reference', st || '-' || n,
      'invoice_date', (now() at time zone 'Africa/Cairo')::date, 'token', gen_random_uuid(), 'lines', jsonb_build_array(
        jsonb_build_object('item_id', sy, 'quantity', 100, 'package_cost', n))));
    insert into sp_res(chk, ok) values (case n when 240 then '05 same cost: not queued' else '06 higher cost: queued, price kept' end,
      (select current_sale_price = 6 from public.inventory_items where id = sy)
      and (select count(*) from clinic_finance.supply_price_reviews q where q.item_id = sy and q.status = 'pending') = case n when 240 then 0 else 1 end);
  end loop;
end $t$;
select n, chk, ok from sp_res order by n;
rollback;
