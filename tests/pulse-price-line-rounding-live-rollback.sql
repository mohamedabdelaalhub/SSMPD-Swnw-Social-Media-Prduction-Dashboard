-- Live dry-run of 20261223040000_pulse_price_line_rounding — ONE transaction ending in ROLLBACK, as postgres. THROWAWAY actor, patient,
-- booking, visit, orders and invoices in the live reception workspace (all rolled back). Prints prices and counts only, no names of people.
-- It rebuilds the reception catalogue once (row 05), so run it at a quiet moment.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '120s';
create temp table pl_r(chk text, ok boolean, detail text);
create temp table pl_c(k text primary key, v text);
create temp table pl_b as select s.id, s.booking_code code, clinic_prices.resolve(s.id, s.base_price, clinic_reception.today()) r from public.pricing_services s where s.active;
create temp table pl_t as select t.workspace_id, t.pricing_package_id, t.name, t.price from clinic_reception.package_templates t where t.active;
create temp table pl_d as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m from pg_proc p
  where p.oid in ('clinic_prices.resolve(uuid,numeric,date,uuid)'::regprocedure, 'clinic_reception.order_patient_estimate(uuid)'::regprocedure,
    'clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)'::regprocedure, to_regprocedure('public.clinic_reception_cross_shift(uuid,text,jsonb,uuid)'),
    coalesce(to_regprocedure('ro_inner.clinic_reception_collect_review(uuid,uuid)'), to_regprocedure('public.clinic_reception_collect_review(uuid,uuid)')),
    coalesce(to_regprocedure('ro_inner.clinic_reception_booking_details(uuid,uuid)'), to_regprocedure('public.clinic_reception_booking_details(uuid,uuid)')));
insert into pl_c select 'orders', md5(coalesce(string_agg(o.id::text || o.price || o.quantity || o.status, ',' order by o.id), '')) from clinic_reception.orders o;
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
insert into pl_r select '01 pulse services keep the exact price', count(*) > 0 and bool_and((n.r->>'price') = (n.x->>'price') and not n.r ? 'price_before_rounding'),
    string_agg(n.code || ': ' || (b.r->>'price') || ' → ' || (n.r->>'price'), ' · ' order by n.code)
  from (select s.id, s.booking_code code, clinic_prices.resolve(s.id, s.base_price, clinic_reception.today()) r,
               clinic_prices.resolve_before_rounding(s.id, s.base_price, clinic_reception.today(), null) x
          from public.pricing_services s join clinic_reception.laser_pulse_services l on l.service_code = s.booking_code where s.active) n join pl_b b on b.id = n.id;
insert into pl_r select '02 every other service resolves exactly as before', count(*) filter (where b.r is distinct from clinic_prices.resolve(s.id, s.base_price, clinic_reception.today())) = 0,
    count(*) || ' services compared' from pl_b b join public.pricing_services s on s.id = b.id where not clinic_prices.is_pulse(s.id);

do $t$
declare u uuid := gen_random_uuid(); a uuid; w uuid; pt uuid; pr uuid; sv uuid; ap uuid; vi uuid; o uuid; i record; x record; e numeric; out text := ''; good boolean := true; normal text;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'pl-' || left(u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'pl-' || left(u::text, 8) || '@invalid.test', 'تجربة (rollback)', 'super_admin', true) returning id into a;
  perform set_config('request.jwt.claim.sub', u::text, true), set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select p.id into pr from clinic_reception.providers p where p.workspace_id = w limit 1;
  select s.id into sv from clinic_reception.services s where s.workspace_id = w order by (s.code in (select service_code from clinic_reception.laser_pulse_services)) desc, s.active desc limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (w, 'PL-' || left(u::text, 8), 'تجربة تراجع', '', a) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (w, pt, pr, sv, '2099-01-05 10:00+02', '2099-01-05 10:20+02', 'booked', a) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (w, ap, pt, 'open', a) returning id into vi;
  for x in select * from (values (335, 0.50, 0, 168), (150, 0.50, 0, 75), (1766, 0.50, 0, 883), (1, 350, 15, 298), (2, 300, 0, 600)) z(q, p, disc, want) loop
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, discount, snapshot, status, created_by)
      select w, vi, sv, pr, x.q, x.p, x.disc, to_jsonb(s), 'ordered', a from clinic_reception.services s where s.id = sv returning id into o;
    update clinic_reception.orders set quantity = x.q, price = x.p, discount = x.disc where id = o;   -- whatever the insert triggers set
    e := clinic_reception.order_patient_estimate(o);
    insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description)
      select w, pt, vi, o, 'service', round(d.price * d.quantity, 2) - round(round(d.price * d.quantity, 2) * d.discount / 100, 2), 'تجربة' from clinic_reception.orders d where d.id = o
      returning amount, patient_rounding into i;
    good := good and e = x.want and i.amount = x.want;
    out := out || x.q || ' x ' || x.p || case when x.disc > 0 then ' - ' || x.disc || '%' else '' end || ' → asked ' || e || ', invoice ' || i.amount || ' · ';
  end loop;
  insert into pl_r values ('03 asked = invoiced = rounded line total (335→168, 150→75, 1766→883, normal 350-15%→298, 2x300→600)', good, out);
end $t$;
insert into pl_r select '04 all six bodies patched, each on the live function itself', count(*) = 6 and count(*) = (select count(*) from pl_d), string_agg(s.sig, ' · ' order by s.sig)
  from clinic_prices.pulse_saved_defs s join pl_d d on d.sig = s.sig and d.m <> md5(pg_get_functiondef(s.sig::regprocedure));
do $s$ declare w uuid; t0 timestamptz; ms int := 0; begin
  for w in select id from clinic_reception.workspaces where mode = 'live' loop
    t0 := clock_timestamp(); perform clinic_reception.sync_catalog(w); ms := greatest(ms, (extract(epoch from clock_timestamp() - t0) * 1000)::int);
  end loop;
  insert into pl_r select '05 next reception load: new version at the exact price', count(*) > 0 and bool_and(s.price = round((clinic_prices.resolve_before_rounding(p.id, p.base_price, clinic_reception.today(), null)->>'price')::numeric, 2)),
      string_agg(s.code || ' v' || s.version || ' = ' || s.price, ' · ') || ' (' || ms || ' ms)'
    from clinic_reception.services s join public.pricing_services p on p.id = s.pricing_service_id join clinic_reception.workspaces k on k.id = s.workspace_id and k.mode = 'live'
   where s.active and clinic_prices.is_pulse(p.id) and coalesce(jsonb_array_length(p.supplies_used), 0) = 0 and coalesce(p.profit_margin_percent, 0) = 0;
end $s$;
insert into pl_r select '06 REVIEW package prices that move (none = nothing to review)', true, coalesce(string_agg(b.name || ': ' || b.price || ' → ' || n.price, ' · '), 'none')
  from pl_t b join clinic_reception.package_templates n on n.workspace_id = b.workspace_id and n.pricing_package_id = b.pricing_package_id and n.active where n.price <> b.price;
insert into pl_r select '07 REVIEW still on the doubled price (not touched)', true,
    (select count(*) from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id join clinic_reception.visits v on v.id = o.visit_id join clinic_reception.patients p on p.id = v.patient_id
        where p.file_no not like 'PL-%' and o.status = 'ordered' and o.entitlement_id is null and s.pricing_evidence ? 'price_before_rounding'
        and s.code in (select service_code from clinic_reception.laser_pulse_services)) || ' open orders · '
    || (select count(*) from clinic_reception.appointments ap join clinic_reception.services s on s.id = ap.service_id join clinic_reception.patients p on p.id = ap.patient_id
        where p.file_no not like 'PL-%' and ap.status = 'booked' and s.pricing_evidence ? 'price_before_rounding'
        and s.code in (select service_code from clinic_reception.laser_pulse_services)) || ' bookings';
insert into pl_r select '08 existing orders untouched', (select v from pl_c where k = 'orders') = md5(coalesce(string_agg(o.id::text || o.price || o.quantity || o.status, ',' order by o.id), '')), count(*)::text
  from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id join clinic_reception.patients p on p.id = v.patient_id where p.file_no not like 'PL-%';
-- >>> rollback >>>
do $$ declare d text; begin
  for d in select def from clinic_prices.pulse_saved_defs loop execute d; end loop;
end $$;
drop table clinic_prices.pulse_saved_defs;
drop function clinic_prices.is_pulse(uuid);
select nextval('clinic_reception.catalog_input_epoch');
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into pl_r select '09 rollback restores every body', count(*) = 6 and bool_and(md5(pg_get_functiondef(d.sig::regprocedure)) = d.m), count(*) || ' functions' from pl_d d;
select * from pl_r order by chk;
rollback;
