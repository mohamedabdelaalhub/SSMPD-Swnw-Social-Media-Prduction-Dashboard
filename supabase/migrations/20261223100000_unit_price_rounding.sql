-- Rounding falls on the UNIT price only; a total is never rounded (owner 2026-12-23, replaces «بلاش القروش» 20261220100000):
--   «أقل من جنيه ما تتقربش … أقل من 50 جنيه يتقرب لأقرب ربع جنيه … أكثر من 50 جنيه فما طالع تتقرب لأقرب جنيه»
--   «ما ينفعش نعمل تقريب على اجمالي فاتورة … الاجمالي لازم يبقى دقيق جدا … لو خد 999 يبقى الاجمالي 499.5».
--   Laser pulses are exempt at every price (0.50, 1.35, 1.50 stay). Nearest confirmed by the owner the same day («موافق على 1»).
--   Unit prices: price lists when the reception reads them (list data untouched), reception items, inventory items. Contract prices: as before.
--   Exact to the piaster: order lines, estimates, invoices, percent discounts, the payer's and the patient's share.
--   Direction = ONE switch: select clinic_prices.set_unit_rounding('up' | 'nearest'). It starts on 'nearest', the owner's choice.
--   Not rewritten: issued invoices, receipts, the 4118 balance, orders / bookings already made, stored item prices (they follow at their next write).
-- Rollback: supabase/rollbacks/20261223100000_unit_price_rounding.rollback.sql — live dry-run: tests/unit-price-rounding-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_prices.round_unit(numeric)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_prices.is_pulse(uuid)') is null or to_regprocedure('clinic_reception.invoice_round_patient()') is null then raise exception 'طبّق 20261220100000 و 20261223040000 الأول'; end if;
end $$;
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
commit;
