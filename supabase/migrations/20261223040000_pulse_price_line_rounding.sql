-- A laser pulse is priced one by one, so its price keeps the piasters and the whole-pound rounding falls on the LINE total.
-- 20261220100000 («بلاش القروش») rounds the UNIT price up in clinic_prices.resolve: 0.50 per pulse became 1.00, i.e. double.
--   1. clinic_prices.resolve does not round a service listed in clinic_reception.laser_pulse_services (the existing pulse list, by code).
--      Every other service resolves exactly as before; contract prices are untouched (they were never rounded).
--   2. The invoice already rounds its total up (invoice_round_patient). The amounts shown / asked for BEFORE the invoice now follow the same
--      rule: order_patient_estimate, the cross-shift limit, the collect review, the booking details and
--      the day movements report. Package lines keep their value.
--   3. The catalogue epoch is bumped: the reception makes a new service version on its next load. Orders already on a visit and bookings
--      keep the version they were made with — nothing existing is rewritten here.
-- Side effect to check: a package WITHOUT a fixed price is built from quantity x service price, so its template price follows the pulse price.
-- Rollback: supabase/rollbacks/20261223040000_pulse_price_line_rounding.rollback.sql — live dry-run: tests/pulse-price-line-rounding-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_prices.is_pulse(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_prices.resolve_before_rounding(uuid,numeric,date,uuid)') is null or to_regprocedure('clinic_prices.round_patient(numeric)') is null
     or to_regprocedure('clinic_reception.order_patient_estimate(uuid)') is null or to_regclass('clinic_reception.laser_pulse_services') is null
     or to_regclass('clinic_reception.catalog_input_epoch') is null then raise exception 'طبّق 20261220100000 (بلاش القروش) والملفات اللي قبله الأول'; end if;
  if position('resolve_before_rounding' in (select prosrc from pg_proc where oid = 'clinic_prices.resolve(uuid,numeric,date,uuid)'::regprocedure)) = 0 then
    raise exception 'clinic_prices.resolve اتغيرت على السيرفر — راجع قبل التطبيق'; end if;
end $$;
-- >>> body >>>
create function clinic_prices.is_pulse(p_service uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.pricing_services s join clinic_reception.laser_pulse_services l on l.service_code = s.booking_code where s.id = p_service)
$$;
revoke all on function clinic_prices.is_pulse(uuid) from public, anon, authenticated;

create table clinic_prices.pulse_saved_defs(sig text primary key, def text not null);
alter table clinic_prices.pulse_saved_defs enable row level security;
revoke all on clinic_prices.pulse_saved_defs from public, anon, authenticated;
insert into clinic_prices.pulse_saved_defs
  select x.f::regprocedure::text, pg_get_functiondef(x.f::regprocedure)
    from unnest(array['clinic_prices.resolve(uuid,numeric,date,uuid)', 'clinic_reception.order_patient_estimate(uuid)']) x(f);

-- 1. the price of ONE pulse keeps its piasters; every other service keeps the whole-pound unit price of 20261220100000
create or replace function clinic_prices.resolve(p_service uuid, p_base numeric, p_date date, p_contract uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb; pr numeric;
begin
  r := clinic_prices.resolve_before_rounding(p_service, p_base, p_date, p_contract);   -- arguments passed through unchanged (its refusals too)
  if p_contract is null and jsonb_typeof(r->'price') = 'number' then
    pr := (r->>'price')::numeric;
    if pr > 0 and pr <> ceil(pr) and not clinic_prices.is_pulse(p_service) then
      r := r || jsonb_build_object('price', clinic_prices.round_patient(pr), 'price_before_rounding', pr);
    end if;
  end if;
  return r;
end $$;
revoke all on function clinic_prices.resolve(uuid, numeric, date, uuid) from public, anon, authenticated;

-- 2. what the patient is asked for BEFORE the invoice exists = what the invoice will say (invoice_round_patient + the coverage line)
create or replace function clinic_reception.order_patient_estimate(p_order uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when o.status <> 'ordered' or o.entitlement_id is not null then 0
              when c.cover > 0 and c.cover < clinic_prices.round_patient(n.net) then clinic_prices.round_patient(clinic_prices.round_patient(n.net) - c.cover)
              else greatest(clinic_prices.round_patient(n.net) - greatest(c.cover, 0), 0) end
    from clinic_reception.orders o
    cross join lateral (select round(o.price * o.quantity, 2) - round(round(o.price * o.quantity, 2) * coalesce(o.discount, 0) / 100, 2) net) n
    cross join lateral (select round(n.net * coalesce((select (q.snapshot->>'coverage')::numeric from clinic_reception.order_quotes q where q.order_id = o.id), 0) / 100, 2) cover) c
   where o.id = p_order
$$;
revoke all on function clinic_reception.order_patient_estimate(uuid) from public, anon, authenticated;

-- 3. four bodies that add up a not-yet-invoiced line themselves (by signature: the body may sit in ro_inner behind its public wrapper; the
--    line must be there exactly once; package lines keep their value). Day movements follows too: it compares «المستحق» with what was collected.
do $$
declare a text[]; fn regprocedure; d text; pairs text[][] := array[
  ['select sum(o.price * o.quantity * (1 - o.discount / 100)) from clinic_reception.orders o where o.visit_id = v.id and o.status = ''ordered''',
   'select sum(case when o.entitlement_id is null then clinic_prices.round_patient(round(o.price * o.quantity * (1 - o.discount / 100), 2)) else o.price * o.quantity * (1 - o.discount / 100) end) from clinic_reception.orders o where o.visit_id = v.id and o.status = ''ordered''', 'clinic_reception_cross_shift(uuid,text,jsonb,uuid)'],
  ['''amount'', coalesce(i.amount, round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2))',
   '''amount'', coalesce(i.amount, case when o.entitlement_id is null then clinic_prices.round_patient(round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2)) end, round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2))', 'clinic_reception_collect_review(uuid,uuid)'],
  ['''due'', coalesce(i.amount, round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2))',
   '''due'', coalesce(i.amount, case when o.entitlement_id is null then clinic_prices.round_patient(round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2)) end, round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2))', 'clinic_reception_booking_details(uuid,uuid)'],
  ['''due'', coalesce(i.amount, round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2))',
   '''due'', coalesce(i.amount, case when o.entitlement_id is null then clinic_prices.round_patient(round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2)) end, round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2))', 'clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)']];
begin
  foreach a slice 1 in array pairs loop
    fn := case when a[3] like 'clinic_finance.%' then to_regprocedure(a[3]) else coalesce(to_regprocedure('ro_inner.' || a[3]), to_regprocedure('public.' || a[3])) end;
    if fn is null then raise exception 'الدالة % مش موجودة', a[3]; end if;
    d := pg_get_functiondef(fn);
    if (length(d) - length(replace(d, a[1], ''))) / length(a[1]) <> 1 then raise exception 'السطر المتوقع مش موجود مرة واحدة بالظبط في %', fn; end if;
    insert into clinic_prices.pulse_saved_defs values (fn::regprocedure::text, d);
    execute replace(d, a[1], a[2]);
  end loop;
end $$;

-- 4. the reception picks the price up on its next load (a new service version; open orders and bookings are NOT rewritten)
select nextval('clinic_reception.catalog_input_epoch');
notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
