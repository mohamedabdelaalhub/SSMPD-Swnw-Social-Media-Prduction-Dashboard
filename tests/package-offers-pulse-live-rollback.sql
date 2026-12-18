-- Live dry run of 20261216210000_package_offers_pulse. Ends in ROLLBACK: nothing is kept.
-- Before: the price list the owner sees (old → new). Then the migration body verbatim, then the checks. A throwaway patient
-- (and a throwaway reception login as its creator) is used only to prove the months validity on a sold package.
-- Expected: 10 PASS rows (po_result), 0 FAIL.
begin;
create temp table po_result(n serial, step text, ok boolean, note text);
-- the owner's diff, BEFORE (current live values)
select 'before' part, p.name, p.booking_fixed_price, p.booking_validity_days, p.booking_min_first_percent, p.booking_visits
  from public.pricing_packages p
 where p.active and (p.name ~ '(كانديلا|ليزر)') order by p.name;
-- >>> body >>>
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
-- <<< body <<<
-- the owner's diff, AFTER (old → new, from the backup)
select 'diff' part, p.name, (b.row_before->>'booking_fixed_price') old_price, p.booking_fixed_price new_price,
       (select string_agg(distinct o.price::text, ',') from clinic_prices.package_offers o where o.pricing_package_id = p.id) offer_price,
       (b.row_before->>'booking_validity_days') old_days, p.booking_validity_months months, (b.row_before->>'booking_min_first_percent') old_first,
       p.booking_min_first_percent new_first
  from clinic_prices.package_offer_pkg_backup b join public.pricing_packages p on p.id = b.id order by p.name;
do $$
declare today date := (now() at time zone 'Africa/Cairo')::date; pulse uuid; ws uuid; okb boolean; rec_u uuid := gen_random_uuid(); rec uuid; pt uuid; k uuid; ex date;
        tpl uuid; m int; cnt int; v numeric;
begin
  select id into pulse from public.pricing_services where booking_code = '0001228';
  -- the 4 pulse packages = the rows the migration gave package offers to
  insert into po_result(step, ok, note) values ('01 the 4 Candela packages: normal fixed 800/2250/3500/6500, months 3/3/3/4, first payment 100%',
    (select count(*) = 4 and bool_and(p.booking_min_first_percent = 100)
            and bool_and((p.booking_fixed_price::numeric, p.booking_validity_months) in ((800::numeric,3),(2250::numeric,3),(3500::numeric,3),(6500::numeric,4)))
       from public.pricing_packages p where p.id in (select distinct pricing_package_id from clinic_prices.package_offers)),
    (select string_agg(p.name || ': ' || p.booking_fixed_price || ' / ' || coalesce(p.booking_validity_months::text, '-') || 'm / first ' || coalesce(p.booking_min_first_percent::text, '-'), ' | ' order by p.booking_fixed_price)
       from public.pricing_packages p where p.id in (select distinct pricing_package_id from clinic_prices.package_offers)));
  insert into po_result(step, ok, note) values ('02 8 whole-month windows × 4 packages, offer 450/1350/2200/4300',
    (select count(*) = 32 and count(distinct valid_from) = 8 and bool_and(extract(day from valid_from) = 1 and valid_to = (valid_from + interval '1 month' - interval '1 day')::date)
            and bool_and(price in (450,1350,2200,4300)) from clinic_prices.package_offers), null);
  insert into po_result(step, ok, note) values ('03 in December 2026 the offer price applies',
    (select bool_and(clinic_prices.package_offer_price(id, date '2026-12-20') = (select max(o.price) from clinic_prices.package_offers o where o.pricing_package_id = p.id))
       from public.pricing_packages p where p.id in (select pricing_package_id from clinic_prices.package_offers)), null);
  insert into po_result(step, ok, note) values ('04 January 2027 / April 2027 (no offer) → normal price',
    (select bool_and(clinic_prices.package_offer_price(pricing_package_id, date '2027-01-15') is null and clinic_prices.package_offer_price(pricing_package_id, date '2027-04-15') is null)
       from clinic_prices.package_offers), null);
  insert into po_result(step, ok, note) values ('05 Candela per pulse: 0.50 on 2026-12-20 (offer), 1.00 on 2027-01-15',
    (clinic_prices.resolve(pulse, 1, date '2026-12-20')->>'price')::numeric = 0.5 and clinic_prices.resolve(pulse, 1, date '2026-12-20')->>'source' = 'offer'
      and (clinic_prices.resolve(pulse, 1, date '2027-01-15')->>'price')::numeric = 1,
    (clinic_prices.resolve(pulse, 1, date '2026-12-20'))::text);
  insert into po_result(step, ok, note) values ('06 15 area packages moved to the sheet',
    (select count(*) = 15 from clinic_prices.package_offer_pkg_backup b join public.pricing_packages p on p.id = b.id where p.name ~ '3 جلسات'), null);
  -- reception: re-sync every live workspace (as the first read of the day would) and read the active template price
  for ws in select id from clinic_reception.workspaces where mode = 'live' loop perform clinic_reception.sync_catalog(ws); end loop;
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.created_at limit 1;
  select count(*), bool_and(t2.price = coalesce(clinic_prices.package_offer_price(t2.pricing_package_id, today), pp.booking_fixed_price)) into cnt, okb
    from clinic_reception.package_templates t2 join public.pricing_packages pp on pp.id = t2.pricing_package_id
   where t2.workspace_id = ws and t2.active and t2.pricing_package_id in (select id from clinic_prices.package_offer_pkg_backup);
  insert into po_result(step, ok, note) values ('07 reception templates (after sync) sell at today''s price: offer in an offer month, else the normal fixed price',
    cnt = 19 and coalesce(okb, false), cnt || ' active templates');
  insert into po_result(step, ok, note) values ('08 no catalogue issue for these packages after the sync',
    not exists (select 1 from clinic_reception.catalog_issues ci where ci.workspace_id = ws and ci.source_id in (select id from clinic_prices.package_offer_pkg_backup)),
    (select string_agg(ci.detail, ' | ') from clinic_reception.catalog_issues ci where ci.workspace_id = ws and ci.source_id in (select id from clinic_prices.package_offer_pkg_backup)));
  -- a package sold today on the 10000-pulse template expires in 4 months (throwaway patient)
  select t3.id, pp.booking_validity_months into tpl, m from clinic_reception.package_templates t3 join public.pricing_packages pp on pp.id = t3.pricing_package_id
   where t3.workspace_id = ws and t3.active and pp.booking_validity_months = 4 limit 1;
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (rec_u, 'authenticated', 'authenticated', 'po-rec-dryrun-' || left(rec_u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (rec_u, 'po-rec-dryrun-' || left(rec_u::text, 8) || '@invalid.test', 'تجربة استقبال (rollback)', 'reception', true) returning id into rec;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DRY-PO-' || left(gen_random_uuid()::text, 6), 'مريض تجربة عروض نبضات — يتلغي', '', rec) returning id into pt;
  begin
    insert into clinic_reception.packages(workspace_id, patient_id, template_id, name, contract_price, visits, expires_on, terms, funded, recognized, created_by)
      select ws, pt, t3.id, t3.name, t3.price, t3.visits, today + 1, t3.terms, 0, 0, rec from clinic_reception.package_templates t3 where t3.id = tpl returning id, expires_on into k, ex;
    select contract_price into v from clinic_reception.packages where id = k;
  exception when others then ex := null; v := null; raise notice 'package insert: %', sqlerrm; end;
  insert into po_result(step, ok, note) values ('09 sold today: expires sale date + 4 months (not days)', ex = (today + interval '4 months')::date, coalesce(ex::text, 'not sold'));
  insert into po_result(step, ok, note) values ('10 sold in December: contract price = the offer price 4300', v = 4300, coalesce(v::text, 'not sold'));
end $$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, note from po_result order by n;
rollback;
