-- Seasonal OFFER prices for packages + the laser pulse (Candela) offers (owner 2026-12-16 via main 9: «العرض شغال الشهر كله — العروض
-- علي الباقات — المواسم كلها نفس السعر»; answers: per-pulse 1 → 0.5 in the offer months too, validity in MONTHS from the sale date,
-- full payment at the first session, and «حدثها من ارقام الملف» for the 15 Candela 3-session area packages). Source: the staff file
-- laser_prices_new_update.xlsx, sheet «عروض نبضات» (no patient data).
-- MECHANISM (generic, reusable for any package season):
--   * clinic_prices.package_offers(pricing_package_id, valid_from, valid_to, price): a dated package price; two offers of the same
--     package may not overlap («one price per day»). clinic_prices.package_offer_price(package, day) → the price or null.
--   * the reception template price follows the day: clinic_reception.sync_catalog's package fingerprint includes today's offer price
--     (anchored one-line patch), so the first catalogue sync of a window's first day / the day after its last day makes a new template
--     version; clinic_reception.package_template_fixed_price (BEFORE INSERT on templates) puts the offer price first, then the fixed
--     price; public.pricing_package_fixed_price_sync keeps an offer price on active templates when the normal fixed price changes.
--     package_offers rows bump clinic_reception.catalog_input_epoch like every other catalogue input.
--   * public.pricing_packages.booking_validity_months (null = days as today): a package sold from such a template expires on the Cairo
--     sale date + N months (BEFORE INSERT on clinic_reception.packages).
--   A package sold in an offer month keeps its contract price for its whole validity (contract_price is a snapshot, unchanged).
-- DATA:
--   * the 4 Candela pulse packages (1000 / 3000 / 5000 / 10000 pulses of 0001228, today fixed at the offer prices 450 / 1350 / 2200 /
--     4300 all year): normal fixed price 800 / 2250 / 3500 / 6500; offer 450 / 1350 / 2200 / 4300 in 2026-12, 2027-02, 2027-03, 2027-05,
--     2027-07, 2027-08, 2027-09, 2027-12 (whole months); validity 3 / 3 / 3 / 4 months (days 90 / 90 / 90 / 120 for the screens);
--     first payment 100 %. OFF-SEASON the price becomes the normal one (flagged for the owner in the PR).
--   * Candela per-pulse 0001228: one OFFER list per window at 0.50 (the existing list_kind 'offer', like «وايت فرايداي»).
--   * the 15 «كانديلا 3 جلسات» area packages: fixed price → the sheet (old value checked first; refused if anything differs).
-- Guards: every package / service is found exactly once with the value checked live on 2026-12-16 — otherwise nothing is applied.
-- Rollback: supabase/rollbacks/20261216210000_package_offers_pulse.rollback.sql. Live dry-run: tests/package-offers-pulse-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_prices.package_offers') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.sync_catalog(uuid)') is null or to_regprocedure('clinic_reception.package_template_fixed_price()') is null
     or to_regprocedure('public.pricing_package_fixed_price_sync()') is null or to_regprocedure('clinic_reception.catalog_input_changed()') is null then
    raise exception 'مكونات الباكجات / الكتالوج مش موجودة'; end if;
end $$;

create table clinic_prices.package_offer_saved_defs(name text primary key, def text not null);
alter table clinic_prices.package_offer_saved_defs enable row level security;
revoke all on clinic_prices.package_offer_saved_defs from public, anon, authenticated;

-- 1. the dated package price
create table clinic_prices.package_offers(
  id uuid primary key default gen_random_uuid(),
  pricing_package_id uuid not null references public.pricing_packages(id),
  valid_from date not null, valid_to date not null,
  price numeric(14,2) not null check (price > 0 and price::text not in ('NaN', 'Infinity')),
  note text not null default '',
  created_by uuid references public.admins(id), created_at timestamptz not null default now(),
  check (valid_to >= valid_from));
create index package_offers_pkg on clinic_prices.package_offers(pricing_package_id, valid_from);
alter table clinic_prices.package_offers enable row level security;
revoke all on clinic_prices.package_offers from public, anon, authenticated;

create function clinic_prices.guard_package_offer() returns trigger language plpgsql set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from clinic_prices.package_offers o where o.pricing_package_id = new.pricing_package_id and o.id <> new.id
              and daterange(o.valid_from, o.valid_to, '[]') && daterange(new.valid_from, new.valid_to, '[]')) then
    raise exception 'فيه عرض تاني لنفس الباكج في نفس الأيام — سعر واحد لكل يوم'; end if;
  return new;
end $$;
revoke all on function clinic_prices.guard_package_offer() from public, anon, authenticated;
create trigger package_offer_guard before insert or update on clinic_prices.package_offers for each row execute function clinic_prices.guard_package_offer();
create constraint trigger catalog_input_changed after insert or delete or update on clinic_prices.package_offers
  deferrable initially deferred for each row execute function clinic_reception.catalog_input_changed();

create function clinic_prices.package_offer_price(p_package uuid, p_day date) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select o.price from clinic_prices.package_offers o where o.pricing_package_id = p_package and p_day between o.valid_from and o.valid_to
   order by o.valid_from desc limit 1
$$;
revoke all on function clinic_prices.package_offer_price(uuid, date) from public, anon, authenticated;

-- 2. template price follows the day (offer first, then the fixed price)
insert into clinic_prices.package_offer_saved_defs values
  ('clinic_reception.package_template_fixed_price()', pg_get_functiondef('clinic_reception.package_template_fixed_price()'::regprocedure)),
  ('public.pricing_package_fixed_price_sync()', pg_get_functiondef('public.pricing_package_fixed_price_sync()'::regprocedure)),
  ('clinic_reception.sync_catalog(uuid)', pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure));

create or replace function clinic_reception.package_template_fixed_price() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare fp numeric; op numeric;
begin
  if new.pricing_package_id is not null then
    op := clinic_prices.package_offer_price(new.pricing_package_id, clinic_reception.today());
    select booking_fixed_price into fp from public.pricing_packages where id = new.pricing_package_id;
    if op is not null then new.price := op; elsif fp is not null then new.price := fp; end if;
  end if;
  return new;
end $$;
revoke all on function clinic_reception.package_template_fixed_price() from public, anon, authenticated;

create or replace function public.pricing_package_fixed_price_sync() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.booking_fixed_price is not null and new.booking_fixed_price is distinct from old.booking_fixed_price then
    update clinic_reception.package_templates
       set price = coalesce(clinic_prices.package_offer_price(new.id, clinic_reception.today()), new.booking_fixed_price)
     where pricing_package_id = new.id and active;
  end if;
  -- clearing the fixed price: the next sync_catalog run cannot see the change (same fingerprint), so retire the active templates
  -- and let sync rebuild them at the margin price.
  if new.booking_fixed_price is null and old.booking_fixed_price is not null then
    update clinic_reception.package_templates set source_fingerprint = null where pricing_package_id = new.id and active;
  end if;
  return new;
end $$;
revoke all on function public.pricing_package_fixed_price_sync() from public, anon, authenticated;

do $$
declare a constant text := 'price:=round(price*(1+x.profit_margin_percent/100),2);finger:=md5(';
        b constant text := 'price:=round(price*(1+x.profit_margin_percent/100),2);price:=coalesce(clinic_prices.package_offer_price(x.id,clinic_reception.today()),price);finger:=md5(';
        d text := pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure); n int;
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في sync_catalog (سعر الباكج) لقيتها % مرة', n; end if;
  execute replace(d, a, b);
end $$;

-- 3. validity in months from the sale date
alter table public.pricing_packages add column booking_validity_months integer check (booking_validity_months is null or booking_validity_months between 1 and 60);
create function clinic_reception.package_validity_months() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare m int;
begin
  select pp.booking_validity_months into m from clinic_reception.package_templates t join public.pricing_packages pp on pp.id = t.pricing_package_id
   where t.id = new.template_id;
  if m is not null then new.expires_on := (clinic_reception.today() + make_interval(months => m))::date; end if;
  return new;
end $$;
revoke all on function clinic_reception.package_validity_months() from public, anon, authenticated;
create trigger trg_package_validity_months before insert on clinic_reception.packages for each row execute function clinic_reception.package_validity_months();

-- 4. data (every pricing package row is kept as it was first, for the exact rollback)
create table clinic_prices.package_offer_pkg_backup(id uuid primary key, row_before jsonb not null);
alter table clinic_prices.package_offer_pkg_backup enable row level security;
revoke all on clinic_prices.package_offer_pkg_backup from public, anon, authenticated;
do $$
declare actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  pulse uuid; pk record; pid uuid; n int; m text; w date; lst uuid;
  months constant date[] := array['2026-12-01','2027-02-01','2027-03-01','2027-05-01','2027-07-01','2027-08-01','2027-09-01','2027-12-01']::date[];
  pulse_pkgs constant jsonb := '[{"n":1000,"old":450,"normal":800,"offer":450,"months":3,"days":90},
                                 {"n":3000,"old":1350,"normal":2250,"offer":1350,"months":3,"days":90},
                                 {"n":5000,"old":2200,"normal":3500,"offer":2200,"months":3,"days":90},
                                 {"n":10000,"old":4300,"normal":6500,"offer":4300,"months":4,"days":120}]';
  -- area: [the exact name after «3 جلسات — », old live price, sheet price] (live names, read-only 2026-12-16)
  areas constant jsonb := '[["البطن",1180,1200],["البطن والضهر",2150,2100],["البكيني",480,500],["البكيني ولاين البكيني وتحت الإبط",750,900],
                            ["الجسم كامل بالبطن والضهر",6350,6500],["الجسم كامل بدون البطن والضهر",4850,5000],["الرجلين بالكامل",2250,2100],
                            ["المؤخرة",1080,1100],["الموستاج",120,150],["الوجه",380,385],["الوجه والرقبة",620,600],["اليدين بالكامل",1270,1300],
                            ["تحت الإبط",380,385],["نصف الرجلين",1270,1300],["نصف اليدين",980,1000]]';
  x jsonb; done jsonb := '[]';
begin
  if actor is null then raise exception 'no actor'; end if;
  select id into pulse from public.pricing_services where booking_code = '0001228' and active;
  if pulse is null then raise exception 'خدمة نبضة كانديلا 0001228 مش موجودة'; end if;

  -- the 4 Candela pulse packages
  for x in select * from jsonb_array_elements(pulse_pkgs) loop
    select count(*), min(p.id::text)::uuid into n, pid from public.pricing_packages p
     where p.active and p.booking_fixed_price = (x->>'old')::numeric
       and jsonb_array_length(p.services_included) = 1
       and p.services_included->0->>'service_id' = pulse::text and (p.services_included->0->>'quantity')::numeric = (x->>'n')::numeric;
    if n <> 1 then raise exception 'باكج كانديلا % نبضة بسعر % لقيته % مرة', x->>'n', x->>'old', n; end if;
    insert into clinic_prices.package_offer_pkg_backup select id, to_jsonb(p) from public.pricing_packages p where id = pid;
    foreach w in array months loop
      insert into clinic_prices.package_offers(pricing_package_id, valid_from, valid_to, price, note, created_by)
        values (pid, w, (w + interval '1 month' - interval '1 day')::date, (x->>'offer')::numeric, 'عروض نبضات كانديلا — المالك 2026-12-16', actor);
    end loop;
    update public.pricing_packages set booking_fixed_price = (x->>'normal')::numeric, booking_validity_months = (x->>'months')::int,
           booking_validity_days = (x->>'days')::int, booking_min_first_percent = 100 where id = pid;
    update clinic_reception.package_templates set source_fingerprint = null where pricing_package_id = pid and active;
    done := done || jsonb_build_object('package', pid, 'pulses', x->'n', 'old', x->'old', 'normal', x->'normal', 'offer', x->'offer', 'months', x->'months');
  end loop;

  -- the 15 Candela 3-session area packages → the sheet
  for x in select * from jsonb_array_elements(areas) loop
    select count(*), min(p.id::text)::uuid into n, pid from public.pricing_packages p
     where p.active and p.name ~ 'كانديلا' and p.name ~ '3 جلسات'
       and btrim(regexp_replace(p.name, '^.*3 جلسات\s*[—-]\s*', '')) = x->>0 and p.booking_fixed_price = (x->>1)::numeric;
    if n <> 1 then raise exception 'باكج المنطقة «%» بسعر % لقيته % مرة', x->>0, x->>1, n; end if;
    insert into clinic_prices.package_offer_pkg_backup select id, to_jsonb(p) from public.pricing_packages p where id = pid on conflict do nothing;
    update public.pricing_packages set booking_fixed_price = (x->>2)::numeric where id = pid;
    done := done || jsonb_build_object('package', pid, 'area', x->>0, 'old', x->1, 'new', x->2);
  end loop;

  -- Candela per pulse: one offer list per window at 0.50
  foreach w in array months loop
    m := to_char(w, 'YYYY-MM');
    insert into clinic_prices.lists(name, version, mode, fallback, valid_from, valid_to, notes, status, created_by, reviewed_by, review_note,
                                    list_kind, issue_year, application_year)
    values ('عرض نبضات كانديلا ' || m, 1, 'fixed', 'base', w, (w + interval '1 month' - interval '1 day')::date,
            'سعر النبضة 0.50 في شهر العرض — المالك 2026-12-16', 'active', actor, actor, 'قرار المالك 2026-12-16 (عروض المواسم)',
            'offer', extract(year from w)::int, extract(year from w)::int)
    returning id into lst;
    insert into clinic_prices.items(list_id, service_id, fixed_price, notes) values (lst, pulse, 0.50, 'عرض نبضات كانديلا');
    done := done || jsonb_build_object('offer_list', lst, 'month', m);
  end loop;

  insert into clinic_prices.audit(actor_id, action, list_id, details)
  values (actor, 'package_offers_pulse', lst, jsonb_build_object('migration', '20261216210000', 'changes', done));
end $$;

notify pgrst, 'reload schema';
commit;
