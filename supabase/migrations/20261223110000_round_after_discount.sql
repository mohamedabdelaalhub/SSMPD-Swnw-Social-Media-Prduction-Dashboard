-- The unit price AFTER a percent discount follows the unit tiers too (owner 2026-12-23 «موافق على 1»: nearest, laser pulses exact, no total
--   is ever rounded). Example (invented): 188 at 30% = 131.60 → 132 for the unit; three units = 396.
--   Every money formula in the system reads price × quantity × (1 − discount/100). None of them changes: ONE last trigger on
--   clinic_reception.orders stores the effective percent that lands on the rounded unit price, and keeps the granted percent beside it.
--   Not touched: existing lines (they follow only if their price or discount is changed before execution), package lines, entity contract lines,
--   pulses, issued invoices. The doctor's fee follows the invoiced net as today.
-- Rollback: supabase/rollbacks/20261223110000_round_after_discount.rollback.sql — live dry-run: tests/round-after-discount-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.unit_after_discount(uuid,numeric,numeric)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_prices.round_unit(numeric)') is null then raise exception 'طبّق 20261223100000 الأول'; end if;
end $$;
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
commit;
