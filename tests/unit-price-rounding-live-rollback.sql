-- LIVE dry-run of 20261223100000_unit_price_rounding (ends in ROLLBACK). One throwaway account, patient and item. Quiet hour: it rebuilds the reception catalogue once.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '300s';
create temp table ur_r(chk text, ok boolean, detail text);
create temp table ur_d as select x.f::regprocedure::text sig, md5(pg_get_functiondef(x.f::regprocedure)) m from unnest(array['clinic_prices.round_patient(numeric)','clinic_prices.resolve(uuid,numeric,date,uuid)',
  'clinic_reception.round_item_price(numeric,numeric)','clinic_reception.price_round_reception()','clinic_reception.price_round_inventory()','clinic_reception.invoice_round_patient()',
  'clinic_reception.set_payer(uuid,uuid,jsonb,uuid)','clinic_reception.payer_quote(uuid,uuid)','clinic_reception.entity_order_payer(uuid,jsonb,uuid)']) x(f) where to_regprocedure(x.f) is not null;
create temp table ur_b as select s.id, (clinic_prices.resolve(s.id, s.base_price, clinic_reception.today())->>'price')::numeric p from public.pricing_services s where s.active;
create temp table ur_t as select workspace_id, pricing_package_id, name, price from clinic_reception.package_templates where active and pricing_package_id is not null;
create temp table ur_i as select md5(coalesce(string_agg(i.id::text || i.amount || i.patient_rounding, ',' order by i.id), '')) m, count(*) n from clinic_reception.invoices i;
-- >>> body >>>
create table clinic_prices.unit_round_saved_defs(sig text primary key, def text not null);
alter table clinic_prices.unit_round_saved_defs enable row level security;
revoke all on clinic_prices.unit_round_saved_defs from public, anon, authenticated;
insert into clinic_prices.unit_round_saved_defs
  select x.f::regprocedure::text, pg_get_functiondef(x.f::regprocedure) from unnest(array['clinic_prices.round_patient(numeric)', 'clinic_prices.resolve(uuid,numeric,date,uuid)',
    'clinic_reception.round_item_price(numeric,numeric)', 'clinic_reception.price_round_reception()', 'clinic_reception.price_round_inventory()', 'clinic_reception.invoice_round_patient()']) x(f);

-- the one switch: 'nearest' or 'up'
create table clinic_prices.unit_rounding(only_row boolean primary key default true check (only_row), direction text not null check (direction in ('nearest', 'up')), changed_at timestamptz not null default now());
alter table clinic_prices.unit_rounding enable row level security;
revoke all on clinic_prices.unit_rounding from public, anon, authenticated;
insert into clinic_prices.unit_rounding(direction) values ('nearest');

-- 1. the UNIT price: under 1 pound untouched · 1 to under 50 → quarter pound · 50 and up → whole pound
create function clinic_prices.round_unit(v numeric) returns numeric
language sql stable security definer set search_path = pg_catalog as $$
  select case when v is null or v < 1 then v
              when (select direction from clinic_prices.unit_rounding) = 'up' then case when v < 50 then ceil(v * 4) / 4 else ceil(v) end
              else case when v < 50 then round(v * 4) / 4 else round(v) end end::numeric(14,2)
$$;
revoke all on function clinic_prices.round_unit(numeric) from public, anon, authenticated;
create function clinic_prices.set_unit_rounding(p_direction text) returns text
language plpgsql security definer set search_path = pg_catalog as $$
begin
  update clinic_prices.unit_rounding set direction = p_direction, changed_at = now();
  perform nextval('clinic_reception.catalog_input_epoch');   -- the reception reads the prices again on its next load
  return p_direction;
end $$;
revoke all on function clinic_prices.set_unit_rounding(text) from public, anon, authenticated;

-- 2. TOTALS are exact: every place that rounded a line, an estimate or the patient's share calls round_patient, which now only drops what is
--    below one piaster (order_patient_estimate, cross shift, collect review, booking details, day movements, the coverage line of the command)
create or replace function clinic_prices.round_patient(v numeric) returns numeric
language sql immutable set search_path = pg_catalog as $$ select round(v, 2) $$;

create or replace function clinic_prices.resolve(p_service uuid, p_base numeric, p_date date, p_contract uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb; pr numeric; u numeric;
begin
  r := clinic_prices.resolve_before_rounding(p_service, p_base, p_date, p_contract);   -- arguments passed through unchanged (its refusals too)
  if p_contract is null and jsonb_typeof(r->'price') = 'number' and not clinic_prices.is_pulse(p_service) then   -- a laser pulse keeps its exact price, whatever it is
    pr := (r->>'price')::numeric; u := clinic_prices.round_unit(pr);
    if u <> pr then r := r || jsonb_build_object('price', u, 'price_before_rounding', pr); end if;
  end if;
  return r;
end $$;

-- 3. the invoice is issued with the amount it is given; nothing new is posted on 4118 (old lines and its balance stay)
create or replace function clinic_reception.invoice_round_patient() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$ begin return new; end $$;

-- 4. item sale prices follow the same unit rule; a rounded price never passes the pharmacy ceiling (then it stays as it is, and is logged)
create or replace function clinic_reception.round_item_price(v numeric, cap numeric) returns numeric
language sql stable set search_path = pg_catalog as $$
  select case when v is null or v <= 0 or (cap is not null and clinic_prices.round_unit(v) > cap) then v else clinic_prices.round_unit(v) end
$$;
create or replace function clinic_reception.price_round_reception() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare cap numeric; r numeric;
begin
  if new.sale_price > 0 and new.sale_price <> clinic_prices.round_unit(new.sale_price) then
    select nullif(to_jsonb(i)->>'max_sale_price', '')::numeric into cap from public.inventory_items i where i.id = new.inventory_item_id;
    r := clinic_reception.round_item_price(new.sale_price, cap);
    if r = new.sale_price then
      insert into clinic_reception.price_round_events(source, inventory_item_id, reception_item_id, from_price, to_price, ceiling)
        values ('reception_items', new.inventory_item_id, new.id, new.sale_price, r, cap);
    end if;
    new.sale_price := r;
  end if;
  return new;
end $$;
create or replace function clinic_reception.price_round_inventory() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare cap numeric := nullif(to_jsonb(new)->>'max_sale_price', '')::numeric; r numeric;
begin
  if new.current_sale_price > 0 and new.current_sale_price <> clinic_prices.round_unit(new.current_sale_price) then
    r := clinic_reception.round_item_price(new.current_sale_price, cap);
    if r = new.current_sale_price then
      insert into clinic_reception.price_round_events(source, inventory_item_id, from_price, to_price, ceiling)
        values ('inventory_items', new.id, new.current_sale_price, r, cap);
    end if;
    new.current_sale_price := r;
  end if;
  return new;
end $$;

-- 5. the entity / letter / coupon answers rounded the patient's share themselves
do $mig$
declare a record; fn regprocedure; d text;
begin
  if to_regprocedure('clinic_reception.entity_order_payer(uuid,jsonb,uuid)') is not null then
    for a in select * from (values
      ('clinic_reception.set_payer(uuid,uuid,jsonb,uuid)', $q$(c->>'total')::numeric - (c->>'claim')::numeric$q$, 1),
      ('clinic_reception.set_payer(uuid,uuid,jsonb,uuid)', $q$pr * (1 - (c->>'percent')::numeric / 100)$q$, 1),
      ('clinic_reception.payer_quote(uuid,uuid)', $q$l.total - l.claim$q$, 1),
      ('clinic_reception.entity_order_payer(uuid,jsonb,uuid)', $q$o.price * o.quantity * (1 - (c->>'percent')::numeric / 100)$q$, 2)) x(f, e, n) loop
      fn := a.f::regprocedure; d := pg_get_functiondef(fn);
      if (length(d) - length(replace(d, 'ceil(' || a.e || ')', ''))) / length('ceil(' || a.e || ')') <> a.n then raise exception 'السطر المتوقع في % اتغيّر', fn; end if;
      insert into clinic_prices.unit_round_saved_defs values (fn::text, d) on conflict (sig) do nothing;
      execute replace(d, 'ceil(' || a.e || ')', 'round(' || a.e || ', 2)');
    end loop;
  end if;
end $mig$;
-- the rewritten bodies keep the access they had: nobody calls them directly
revoke all on function clinic_prices.resolve(uuid, numeric, date, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.invoice_round_patient() from public, anon, authenticated;
revoke all on function clinic_reception.price_round_reception() from public, anon, authenticated;
revoke all on function clinic_reception.price_round_inventory() from public, anon, authenticated;
select nextval('clinic_reception.catalog_input_epoch');
notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

insert into ur_r select '01 the unit rule (nearest)', bool_and(clinic_prices.round_unit(v) = w), string_agg(v || ' → ' || clinic_prices.round_unit(v), ' · ' order by v)
  from (values (0.37, 0.37), (0.50, 0.50), (0.99, 0.99), (1.10, 1.00), (1.50, 1.50), (12.13, 12.25), (49.90, 50.00), (50.49, 50.00), (50.50, 51.00), (297.50, 298.00)) z(v, w);
insert into ur_r select '02 every service = the rule over its exact price, a pulse = its exact price', count(*) > 0 and bool_and(p = case when pulse then x else clinic_prices.round_unit(x) end), count(*) || ' services, ' || count(*) filter (where p <> old) || ' change today, ' || count(*) filter (where pulse) || ' pulses'
  from (select clinic_prices.is_pulse(s.id) pulse, b.p old, (clinic_prices.resolve(s.id, s.base_price, clinic_reception.today())->>'price')::numeric p, (clinic_prices.resolve_before_rounding(s.id, s.base_price, clinic_reception.today(), null)->>'price')::numeric x
          from ur_b b join public.pricing_services s on s.id = b.id) z;
insert into ur_r select '03 REVIEW services whose price changes', true, coalesce(string_agg(code || ': ' || old || ' → ' || p, ' · ' order by code), 'none') from (
  select coalesce(s.booking_code, s.canonical_code) code, b.p old, (clinic_prices.resolve(s.id, s.base_price, clinic_reception.today())->>'price')::numeric p from ur_b b join public.pricing_services s on s.id = b.id) z where p <> old;
do $t$
declare u uuid := gen_random_uuid(); a uuid; w uuid; pt uuid; pr uuid; sv uuid; ap uuid; vi uuid; o uuid; i record; x record; e numeric; out text := ''; good boolean := true; ii uuid; v1 numeric; v2 numeric; v3 numeric; j0 int;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'ur-' || left(u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'ur-' || left(u::text, 8) || '@invalid.test', 'تجربة (rollback)', 'super_admin', true) returning id into a;
  perform set_config('request.jwt.claim.sub', u::text, true), set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  select count(*) into j0 from clinic_reception.journal where source = 'price_rounding';
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select p.id into pr from clinic_reception.providers p where p.workspace_id = w limit 1;
  select s.id into sv from clinic_reception.services s where s.workspace_id = w order by (s.code in (select service_code from clinic_reception.laser_pulse_services)) desc, s.active desc limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (w, 'UR-' || left(u::text, 8), 'تجربة تراجع', '', a) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (w, pt, pr, sv, '2099-01-05 10:00+02', '2099-01-05 10:20+02', 'booked', a) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (w, ap, pt, 'open', a) returning id into vi;
  for x in select * from (values (335, 0.50, 0, 167.50), (999, 0.50, 0, 499.50), (1, 350, 15, 297.50), (3, 33.25, 10, 89.77), (2, 300, 0, 600)) z(q, p, disc, want) loop
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, discount, snapshot, status, created_by)
      select w, vi, sv, pr, x.q, x.p, x.disc, to_jsonb(s), 'ordered', a from clinic_reception.services s where s.id = sv returning id into o;
    update clinic_reception.orders set quantity = x.q, price = x.p, discount = x.disc where id = o;   -- whatever the insert triggers set
    e := clinic_reception.order_patient_estimate(o);
    insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description)
      select w, pt, vi, o, 'service', round(d.price * d.quantity, 2) - round(round(d.price * d.quantity, 2) * d.discount / 100, 2), 'تجربة' from clinic_reception.orders d where d.id = o
      returning amount, patient_rounding into i;
    good := good and e = x.want and i.amount = x.want and i.patient_rounding = 0;
    out := out || x.q || ' x ' || x.p || case when x.disc > 0 then ' - ' || x.disc || '%' else '' end || ' → asked ' || e || ', invoice ' || i.amount || ' · ';
  end loop;
  insert into ur_r values ('04 asked = invoiced = the exact total, nothing new on 4118', good and (select count(*) from clinic_reception.journal where source = 'price_rounding') = j0, out);
  insert into public.inventory_items(name, category, base_unit, markup_percent, current_sale_price, patient_billable, track_lots, pending_review, created_by)
    values ('تجربة تقريب (rollback)', 'تجربة (rollback)', 'قطعة', 0, 177.78, true, false, false, a) returning id, current_sale_price into ii, v1;
  update public.inventory_items set current_sale_price = 12.35 where id = ii returning current_sale_price into v2;
  update public.inventory_items set max_sale_price = 40.15, current_sale_price = 40.13 where id = ii returning current_sale_price into v3;
  insert into ur_r values ('05 item prices: 177.78 → 178, 12.35 → 12.25, 40.13 under a 40.15 ceiling → stays', v1 = 178 and v2 = 12.25 and v3 = 40.13, v1 || ' · ' || v2 || ' · ' || v3);
end $t$;
insert into ur_r select '06 no total is rounded any more: shares and coverage exact', clinic_prices.round_patient(216.45) = 216.45 and not exists (
    select 1 from unnest(array['clinic_reception.set_payer(uuid,uuid,jsonb,uuid)','clinic_reception.payer_quote(uuid,uuid)','clinic_reception.entity_order_payer(uuid,jsonb,uuid)']) f where to_regprocedure(f) is not null and pg_get_functiondef(f::regprocedure) ~ '\mceil\('),
  (select count(*)::text from clinic_prices.unit_round_saved_defs) || ' bodies saved';
insert into ur_r select '07 issued invoices untouched', (select m from ur_i) = md5(coalesce(string_agg(i.id::text || i.amount || i.patient_rounding, ',' order by i.id), '')), count(*)::text
  from clinic_reception.invoices i join clinic_reception.patients p on p.id = i.patient_id where p.file_no not like 'UR-%';
do $s$ declare w uuid; t0 timestamptz; ms int := 0; begin
  for w in select id from clinic_reception.workspaces where mode = 'live' loop
    t0 := clock_timestamp(); perform clinic_reception.sync_catalog(w); ms := greatest(ms, (extract(epoch from clock_timestamp() - t0) * 1000)::int);
  end loop;
  insert into ur_r values ('08 the next reception load, under the 8 s staff limit', ms < 8000, ms || ' ms');
end $s$;
insert into ur_r select '09 REVIEW package prices that move', true, coalesce(string_agg(b.name || ': ' || b.price || ' → ' || n.price, ' · '), 'none')
  from ur_t b join clinic_reception.package_templates n on n.workspace_id = b.workspace_id and n.pricing_package_id = b.pricing_package_id and n.active where n.price <> b.price;
insert into ur_r select '10 REVIEW how often cash meets piasters (last 60 days, today''s lines at their exact total)', true, count(*) || ' lines · with piasters ' || count(*) filter (where t <> trunc(t))
    || ' · not payable with quarter-pound coins ' || count(*) filter (where t * 4 <> trunc(t * 4))
  from (select round(o.price * o.quantity, 2) - round(round(o.price * o.quantity, 2) * coalesce(o.discount, 0) / 100, 2) t from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id join clinic_reception.patients p on p.id = v.patient_id
         where o.entitlement_id is null and o.status = 'completed' and o.created_at > now() - interval '60 days' and p.file_no not like 'UR-%') z;
do $t$ declare s uuid; p1 text; p2 text; begin   -- a pulse above 1 pound: exact as well
  select id into s from public.pricing_services where clinic_prices.is_pulse(id) order by id limit 1;
  p1 := clinic_prices.resolve(s, 1.35, date '2099-01-05')->>'price'; p2 := clinic_prices.resolve(s, 1.50, date '2099-01-05')->>'price';
  insert into ur_r values ('02b a pulse at 1.35 and 1.50 (a date with no list, so the base price answers)', p1::numeric = 1.35 and p2::numeric = 1.5, p1 || ' · ' || p2);
end $t$;
select clinic_prices.set_unit_rounding('up');
insert into ur_r select '11 the switch on «up»', bool_and(clinic_prices.round_unit(v) = w), string_agg(v || ' → ' || clinic_prices.round_unit(v), ' · ' order by v)
  from (values (0.37, 0.37), (1.10, 1.25), (12.25, 12.25), (49.90, 50.00), (50.10, 51.00), (298.00, 298.00)) z(v, w);
-- >>> rollback >>>
do $$ declare d text; begin
  for d in select def from clinic_prices.unit_round_saved_defs loop execute d; end loop;
end $$;
drop function clinic_prices.set_unit_rounding(text);
drop function clinic_prices.round_unit(numeric);
drop table clinic_prices.unit_rounding;
drop table clinic_prices.unit_round_saved_defs;
select nextval('clinic_reception.catalog_input_epoch');
notify pgrst, 'reload schema';
-- <<< rollback <<<

insert into ur_r select '12 rollback restores every body', count(*) >= 6 and bool_and(md5(pg_get_functiondef(d.sig::regprocedure)) = d.m), count(*) || ' functions' from ur_d d;
select * from ur_r order by chk;
rollback;
