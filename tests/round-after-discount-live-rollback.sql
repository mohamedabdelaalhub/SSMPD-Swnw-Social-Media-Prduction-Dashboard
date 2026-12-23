-- LIVE dry-run of 20261223110000_round_after_discount (ends in ROLLBACK). One throwaway account, patient and visit. Quiet hour: clinic_reception.orders is
-- locked for the length of this file. If 20261223100000 is not on the server yet, its exact body runs first inside the same transaction.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '300s';
create temp table rd_r(chk text, ok boolean, detail text);
do $cond$ begin if to_regprocedure('clinic_prices.round_unit(numeric)') is null then execute $base$
-- >>> base >>>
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
-- <<< base <<<
$base$; end if; end $cond$;
create temp table rd_d as select f::regprocedure::text sig, md5(pg_get_functiondef(f::regprocedure)) m from (
  select case when x.f like 'public.%' then coalesce(to_regprocedure('ro_inner.' || substr(x.f, 8)), to_regprocedure(x.f)) else to_regprocedure(x.f) end::text f
    from unnest(array['clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)', 'public.clinic_reception_collect_review(uuid,uuid)', 'public.clinic_reception_booking_details(uuid,uuid)', 'public.clinic_reception_previous_services_full(uuid,uuid)', 'clinic_reception.arrival_before_money_scope(uuid,text,jsonb)', 'public.clinic_reception_line_relief(uuid,text,jsonb,uuid)', 'public.clinic_reception_report_campaign_discounts(text)', 'public.doctor_my_account(date,date,uuid)', 'clinic_reception.line_relief_block_for(uuid,boolean)', 'clinic_reception.line_relief_apply(uuid)', 'clinic_reception.order_discount(uuid,uuid,jsonb,uuid)', 'clinic_reception.order_discount_before_offers(uuid,uuid,jsonb,uuid)', 'clinic_reception.order_discount_before_new_year(uuid,uuid,jsonb,uuid)', 'clinic_reception.order_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)', 'public.clinic_reception_offers_for(uuid,uuid,uuid,uuid,date)', 'clinic_reception.set_payer(uuid,uuid,jsonb,uuid)', 'clinic_reception.entity_order_payer(uuid,jsonb,uuid)']) x(f)) z;
create temp table rd_t as select tgname, pg_get_triggerdef(oid) d from pg_trigger where tgrelid = 'clinic_reception.orders'::regclass and not tgisinternal;
create temp table rd_o as select id, price, quantity, discount from clinic_reception.orders;
-- >>> body >>>
create table clinic_prices.after_discount_saved(kind text not null, name text not null, def text not null, primary key (kind, name));
alter table clinic_prices.after_discount_saved enable row level security;
revoke all on clinic_prices.after_discount_saved from public, anon, authenticated;

-- 1. the unit price after a percent discount: same tiers as the unit price itself; never above the price; a laser pulse stays exact
create function clinic_reception.unit_after_discount(p_service uuid, p_price numeric, p_percent numeric) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when p_percent is null or p_percent <= 0 or p_percent >= 100 or x.v < 1
                or clinic_prices.is_pulse((select s.pricing_service_id from clinic_reception.services s where s.id = p_service)) then x.v
              else least(p_price, clinic_prices.round_unit(x.v)) end
    from (select p_price * (1 - coalesce(p_percent, 0) / 100) v) x
$$;
revoke all on function clinic_reception.unit_after_discount(uuid, numeric, numeric) from public, anon, authenticated;

-- 2. orders.discount = the EFFECTIVE percent every money formula reads (188 at 30% → 132 = 29.787…%), so each of them lands on the rounded unit
--    price without being touched; orders.discount_granted = the percent that was given, filled only when the two differ.
--    numeric(5,2) → numeric rewrites nothing; the triggers written «update of discount» are put back word for word around it.
do $mig$
declare t record; att smallint;
begin
  select attnum into att from pg_attribute where attrelid = 'clinic_reception.orders'::regclass and attname = 'discount';
  insert into clinic_prices.after_discount_saved
    select 'trigger', g.tgname, pg_get_triggerdef(g.oid) from pg_trigger g
     where g.tgrelid = 'clinic_reception.orders'::regclass and not g.tgisinternal and att = any (g.tgattr::smallint[]);
  if exists (select 1 from pg_trigger g join clinic_prices.after_discount_saved s on s.kind = 'trigger' and s.name = g.tgname
              where g.tgrelid = 'clinic_reception.orders'::regclass and g.tgenabled <> 'O') then raise exception 'فيه حارس موقوف على الخدمات — راجعه الأول'; end if;
  for t in select * from clinic_prices.after_discount_saved where kind = 'trigger' loop execute format('drop trigger %I on clinic_reception.orders', t.name); end loop;
  alter table clinic_reception.orders alter column discount type numeric, add column discount_granted numeric(5,2);
  for t in select * from clinic_prices.after_discount_saved where kind = 'trigger' loop execute t.def; end loop;
end $mig$;
comment on column clinic_reception.orders.discount is 'effective percent: price × (1 − discount/100) = the rounded unit price after the discount';
comment on column clinic_reception.orders.discount_granted is 'the percent that was granted, when rounding the unit price after it moved the effective one';

-- first of all triggers: writing the granted percent again is not a change (the other guards compare old and new discount)
create function clinic_reception.order_discount_same() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if old.discount_granted is not null and new.discount = old.discount_granted then new.discount := old.discount; end if;
  return new;
end $$;
revoke all on function clinic_reception.order_discount_same() from public, anon, authenticated;
create trigger "_0_order_discount_same" before update on clinic_reception.orders for each row execute function clinic_reception.order_discount_same();

-- last of all triggers: after every guard has settled the granted percent
create function clinic_reception.order_discount_effective() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare g numeric; changed boolean; u numeric;
begin
  if tg_op = 'INSERT' then changed := true;
  else
    changed := new.discount is distinct from old.discount;
    if not changed and new.price is not distinct from old.price then new.discount_granted := old.discount_granted; return new; end if;
  end if;
  if new.status <> 'ordered' then   -- executed or cancelled: the percent stays exactly as written
    new.discount_granted := case when changed then null else old.discount_granted end; return new;
  end if;
  g := round(case when changed then new.discount else coalesce(old.discount_granted, old.discount) end, 2);
  new.discount := g; new.discount_granted := null;
  if g > 0 and g < 100 and new.price > 0 and new.entitlement_id is null
     and not exists (select 1 from clinic_reception.order_quotes q where q.order_id = new.id) then   -- a package or an entity's contract line: as before
    u := clinic_reception.unit_after_discount(new.service_id, new.price, g);
    if u <> new.price * (1 - g / 100) then
      new.discount := round(100 * (1 - u / new.price), 14); new.discount_granted := g;
    end if;
  end if;
  return new;
end $$;
revoke all on function clinic_reception.order_discount_effective() from public, anon, authenticated;
create trigger zzzzz_order_discount_effective before insert or update on clinic_reception.orders
  for each row execute function clinic_reception.order_discount_effective();

-- 3. what SHOWS or COMPARES the percent reads the granted one; what answers with a net before the line is saved uses the same unit price
do $mig$
declare a record; fn regprocedure; d text; bare text;
begin
  for a in select * from (values
    ('clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)', $q$'discount_percent', o.discount,$q$, $q$'discount_percent', coalesce(o.discount_granted, o.discount),$q$, 1),
    ('public.clinic_reception_collect_review(uuid,uuid)', $q$'discount_percent', o.discount,$q$, $q$'discount_percent', coalesce(o.discount_granted, o.discount),$q$, 1),
    ('public.clinic_reception_booking_details(uuid,uuid)', $q$'discount_percent', o.discount,$q$, $q$'discount_percent', coalesce(o.discount_granted, o.discount),$q$, 1),
    ('public.clinic_reception_previous_services_full(uuid,uuid)', $q$list_price, o.discount, i.amount$q$, $q$list_price, coalesce(o.discount_granted, o.discount) discount, i.amount$q$, 1),
    ('clinic_reception.arrival_before_money_scope(uuid,text,jsonb)', $q$'discount', o.discount,$q$, $q$'discount', coalesce(o.discount_granted, o.discount),$q$, 1),
    ('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)', $q$'discount', oo.discount,$q$, $q$'discount', coalesce(oo.discount_granted, oo.discount),$q$, 1),
    ('public.clinic_reception_report_campaign_discounts(text)', $q$amount, o.discount pct$q$, $q$amount, coalesce(o.discount_granted, o.discount) pct$q$, 1),
    ('public.doctor_my_account(date,date,uuid)', $q$o.price, o.quantity, o.discount,$q$, $q$o.price, o.quantity, coalesce(o.discount_granted, o.discount) discount,$q$, 1),
    ('clinic_reception.line_relief_block_for(uuid,boolean)', $q$coalesce(o.discount, 0) > mine$q$, $q$coalesce(o.discount_granted, o.discount, 0) > mine$q$, 1),
    ('clinic_reception.line_relief_apply(uuid)', $q$select o.discount into cur$q$, $q$select coalesce(o.discount_granted, o.discount) into cur$q$, 1),
    ('clinic_reception.order_discount(uuid,uuid,jsonb,uuid)', $q$round(od.price * od.quantity * (1 - pct / 100), 2)$q$, $q$(select round(x.quantity * clinic_reception.unit_after_discount(x.service_id, x.price, pct), 2) from clinic_reception.orders x where x.id = p_order)$q$, 1),
    ('clinic_reception.order_discount_before_offers(uuid,uuid,jsonb,uuid)', $q$round(od.price * od.quantity * (1 - pct / 100), 2)$q$, $q$(select round(x.quantity * clinic_reception.unit_after_discount(x.service_id, x.price, pct), 2) from clinic_reception.orders x where x.id = p_order)$q$, 1),
    ('clinic_reception.order_discount_before_new_year(uuid,uuid,jsonb,uuid)', $q$round(od.price * od.quantity * 0.6, 2)$q$, $q$(select round(x.quantity * clinic_reception.unit_after_discount(x.service_id, x.price, 40), 2) from clinic_reception.orders x where x.id = p_order)$q$, 1),
    ('clinic_reception.order_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)', $q$round(od.price * od.quantity * (1 - eff / 100), 2)$q$, $q$(select round(x.quantity * clinic_reception.unit_after_discount(x.service_id, x.price, eff), 2) from clinic_reception.orders x where x.id = p_order)$q$, 1),
    ('public.clinic_reception_offers_for(uuid,uuid,uuid,uuid,date)', $q$'net', round(coalesce(base, s.price) * (1 - (chk->>'percent')::numeric / 100), 2),$q$, $q$'net', round(clinic_reception.unit_after_discount(s.id, coalesce(base, s.price), (chk->>'percent')::numeric), 2), 'unit_net', clinic_reception.unit_after_discount(s.id, coalesce(base, s.price), (chk->>'percent')::numeric),$q$, 1),
    ('clinic_reception.set_payer(uuid,uuid,jsonb,uuid)', $q$round(pr * (1 - (c->>'percent')::numeric / 100), 2)$q$, $q$round(clinic_reception.unit_after_discount(ap.service_id, pr, (c->>'percent')::numeric), 2)$q$, 1),
    ('clinic_reception.entity_order_payer(uuid,jsonb,uuid)', $q$round(o.price * o.quantity * (1 - (c->>'percent')::numeric / 100), 2)$q$, $q$round(o.quantity * clinic_reception.unit_after_discount(o.service_id, o.price, (c->>'percent')::numeric), 2)$q$, 2)) x(f, e, r, n) loop
    bare := regexp_replace(a.f, '^public\.', '');
    fn := case when a.f like 'public.%' then coalesce(to_regprocedure('ro_inner.' || bare), to_regprocedure(a.f)) else to_regprocedure(a.f) end;
    if fn is null then raise exception 'الدالة % مش موجودة', a.f; end if;
    d := pg_get_functiondef(fn);
    if (length(d) - length(replace(d, a.e, ''))) / length(a.e) <> a.n then raise exception 'السطر المتوقع في % اتغيّر', fn; end if;
    insert into clinic_prices.after_discount_saved values ('function', fn::text, d);
    execute replace(d, a.e, a.r);
  end loop;
end $mig$;
select nextval('clinic_reception.catalog_input_epoch');
notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

insert into rd_r select '01 lines already saved: price, quantity and percent as they were', count(*) filter (where (o.price, o.quantity, o.discount) is distinct from (b.price, b.quantity, b.discount) or o.discount_granted is not null) = 0, count(*) || ' lines'
  from rd_o b join clinic_reception.orders o on o.id = b.id;
insert into rd_r select '02 every guard on the lines is back word for word, plus two', count(*) = (select count(*) from rd_t) + 2 and count(*) filter (where b.d = pg_get_triggerdef(g.oid)) = (select count(*) from rd_t), count(*) || ' triggers'
  from pg_trigger g left join rd_t b on b.tgname = g.tgname where g.tgrelid = 'clinic_reception.orders'::regclass and not g.tgisinternal;
do $t$
declare u uuid := gen_random_uuid(); a uuid; w uuid; pt uuid; pr uuid; sv uuid; pu uuid; ap uuid; vi uuid; o uuid; o63 uuid; x record; r record; e numeric; amt numeric; out text := ''; good boolean := true; j jsonb;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'rd-' || left(u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'rd-' || left(u::text, 8) || '@invalid.test', 'تجربة (rollback)', 'super_admin', true) returning id into a;
  perform set_config('request.jwt.claim.sub', u::text, true), set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select p.id into pr from clinic_reception.providers p where p.workspace_id = w limit 1;
  select s.id into sv from clinic_reception.services s where s.workspace_id = w and s.active and not coalesce(clinic_prices.is_pulse(s.pricing_service_id), false) and coalesce(s.pricing_evidence->>'source', '') <> 'offer' order by s.id limit 1;
  select s.id into pu from clinic_reception.services s where s.workspace_id = w and clinic_prices.is_pulse(s.pricing_service_id) order by s.id limit 1;
  insert into rd_r select '03 the unit price after a discount', bool_and(clinic_reception.unit_after_discount(sv, z.p, z.d) = z.want), string_agg(z.p || ' - ' || z.d || '% → ' || clinic_reception.unit_after_discount(sv, z.p, z.d), ' · ' order by z.p)
    from (values (188, 30, 132), (350, 15, 298), (63, 30, 44), (30.5, 10, 27.5), (1.2, 30, 0.84), (60, 0.5, 60), (200, 100, 0), (200, 0, 200)) z(p, d, want);
  insert into rd_r select '04 a laser pulse stays exact', pu is not null and bool_and(clinic_reception.unit_after_discount(pu, z.p, z.d) = z.want), string_agg(z.p || ' - ' || z.d || '% → ' || clinic_reception.unit_after_discount(pu, z.p, z.d), ' · ')
    from (values (1.35, 30, 0.945), (1.5, 30, 1.05), (0.5, 30, 0.35)) z(p, d, want);
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (w, 'RD-' || left(u::text, 8), 'تجربة تراجع', '', a) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (w, pt, pr, sv, '2099-01-05 10:00+02', '2099-01-05 10:20+02', 'booked', a) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (w, ap, pt, 'open', a) returning id into vi;
  for x in select * from (values (3, 188, 30, 396, sv), (1, 350, 15, 298, sv), (1, 63, 30, 44, sv), (2, 300, 0, 600, sv), (7, 30.5, 10, 192.5, sv), (999, 0.5, 30, 349.65, pu)) z(q, p, disc, want, s) loop
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, discount, snapshot, status, created_by)
      select w, vi, x.s, pr, x.q, x.p, 0, to_jsonb(s), 'ordered', a from clinic_reception.services s where s.id = x.s returning id into o;
    update clinic_reception.orders set quantity = x.q, price = x.p, discount = x.disc where id = o;
    e := clinic_reception.order_patient_estimate(o);
    select round(d.price * d.quantity, 2) - round(round(d.price * d.quantity, 2) * d.discount / 100, 2) into amt from clinic_reception.orders d where d.id = o;   -- the line of service_operation
    select * into r from clinic_reception.orders d where d.id = o;
    good := good and e = x.want and amt = x.want and round(r.price * r.quantity * (1 - r.discount / 100), 2) = x.want and coalesce(r.discount_granted, r.discount) = x.disc;
    out := out || x.q || ' x ' || x.p || ' - ' || x.disc || '% → ' || e || ' · '; if x.p = 63 then o63 := o; end if;
  end loop;
  insert into rd_r values ('05 asked = invoiced = every report formula, and the granted percent is kept', good, out);
  update clinic_reception.orders set discount = 30 where id = o63; select * into r from clinic_reception.orders where id = o63; good := r.discount_granted = 30 and round(r.price * (1 - r.discount / 100), 2) = 44;
  update clinic_reception.orders set price = 188 where id = o63; select * into r from clinic_reception.orders where id = o63; good := good and r.discount_granted = 30 and round(r.price * (1 - r.discount / 100), 2) = 132;
  update clinic_reception.orders set price = 63 where id = o63;
  insert into rd_r values ('06 the same percent again changes nothing; a new price is rounded again', good, 'ok');
  begin
    j := public.clinic_reception_booking_details(w, ap);
    insert into rd_r values ('07 the booking card shows 30%, not 30.16%', position('30.158' in j::text) = 0 and position('"discount_percent": 30' in j::text) > 0, coalesce((select string_agg(distinct m[1], ' · ') from regexp_matches(j::text, '"discount_percent": ([0-9.]+)', 'g') m), 'none'));
  exception when others then insert into rd_r values ('07 the booking card shows 30%, not 30.16%', false, sqlerrm); end;
  begin
    update clinic_reception.orders set status = 'completed', completed_at = now() where id = o63; select * into r from clinic_reception.orders where id = o63;
    insert into rd_r values ('08 executing the 30% line is not refused and keeps 44', round(r.price * (1 - r.discount / 100), 2) = 44 and r.discount_granted = 30, r.status);
  exception when others then insert into rd_r values ('08 executing the 30% line is not refused and keeps 44', false, sqlerrm); end;
  -- every rewritten screen function answers
  for x in select * from (values ('collect review', format('select public.clinic_reception_collect_review(%L, %L)', w, pt)), ('previous services', format('select public.clinic_reception_previous_services_full(%L, %L)', w, pt)),
      ('arrival due', format('select public.clinic_reception_arrival(%L, %L, jsonb_build_object(%L, %L))', w, 'due', 'visit_id', vi)), ('line relief list', format('select public.clinic_reception_line_relief(%L, %L, %L::jsonb, null)', w, 'list', '{}')),
      ('offers for', format('select public.clinic_reception_offers_for(%L, %L, %L, %L, null)', w, sv, pr, pt)), ('campaign report', 'select public.clinic_reception_report_campaign_discounts()'),
      ('day movements', format('select clinic_finance.day_movements_before_money_scope(null, %L, %L, null)', current_date - 1, current_date)), ('doctor account', 'select public.doctor_my_account(null, null, null)')) z(n, s) loop
    begin execute x.s into j; insert into rd_r values ('09 ' || x.n || ' answers', position('30.158' in j::text) = 0, 'ok');
    exception when others then insert into rd_r values ('09 ' || x.n || ' answers', x.n = 'doctor account' and sqlstate <> '42703', sqlerrm); end;
  end loop;
end $t$;
insert into rd_r select '10 REVIEW lines that still read the raw percent outside a money formula', true, coalesce(string_agg(distinct p.oid::regprocedure::text || ' [' || left(btrim(t.l), 110) || ']', ' · '), 'none')
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace cross join lateral regexp_split_to_table(p.prosrc, E'\n') t(l)
 where s.nspname in ('public', 'ro_inner', 'clinic_reception', 'clinic_finance', 'clinic_prices') and p.prokind = 'f' and p.prosrc like '%clinic_reception.orders%'
   and regexp_replace(t.l, '\m\w+\.discount(, ?0\))? ?/ ?100|coalesce\(\w+\.discount_granted, ?\w+\.discount', '', 'g') ~ '\m(o|oo|o2|od|ord|x)\.discount\M';
create temp table rd_a as select id, round(price * quantity * (1 - discount / 100), 2) net from clinic_reception.orders;
-- >>> rollback >>>
drop trigger "_0_order_discount_same" on clinic_reception.orders;
drop trigger zzzzz_order_discount_effective on clinic_reception.orders;
drop function clinic_reception.order_discount_same();
drop function clinic_reception.order_discount_effective();
do $$ declare s record; begin
  for s in select * from clinic_prices.after_discount_saved where kind = 'function' loop execute s.def; end loop;
end $$;
create table if not exists clinic_prices.after_discount_granted(order_id uuid primary key, granted numeric not null, effective numeric not null, saved_at timestamptz not null default now());
alter table clinic_prices.after_discount_granted enable row level security;
revoke all on clinic_prices.after_discount_granted from public, anon, authenticated;
insert into clinic_prices.after_discount_granted(order_id, granted, effective)
  select id, discount_granted, discount from clinic_reception.orders where discount_granted is not null on conflict (order_id) do nothing;
alter table clinic_reception.orders drop column discount_granted;
comment on column clinic_reception.orders.discount is null;
drop function clinic_reception.unit_after_discount(uuid, numeric, numeric);
drop table clinic_prices.after_discount_saved;
select nextval('clinic_reception.catalog_input_epoch');
notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< rollback <<<
insert into rd_r select '11 rollback restores every body', count(*) = 17 and bool_and(md5(pg_get_functiondef(d.sig::regprocedure)) = d.m), count(*) || ' functions' from rd_d d;
insert into rd_r select '12 rollback leaves every line at the amount the patient was told', count(*) filter (where round(o.price * o.quantity * (1 - o.discount / 100), 2) <> a.net) = 0 and (select count(*) from pg_trigger where tgrelid = 'clinic_reception.orders'::regclass and not tgisinternal) = (select count(*) from rd_t), count(*) || ' lines'
  from rd_a a join clinic_reception.orders o on o.id = a.id;
select * from rd_r order by chk;
rollback;
