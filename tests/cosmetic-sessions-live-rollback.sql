-- Live dry run of 20261216310000_cosmetic_sessions. Ends in ROLLBACK: nothing is kept.
-- Migration body verbatim, then: the live catalogue is re-synced (as the first read does) and the reception copies are checked; a
-- throwaway reception login loads «تشغيل اليوم» and must find the new services and the package. The old → new list is printed.
-- Expected: 7 PASS rows (cs_result), 0 FAIL.
begin;
create temp table cs_result(n serial, step text, ok boolean, note text);
-- >>> body >>>
do $$
declare
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  svc constant jsonb := '[{"name":"كاربوكسي (تنضيف عميق - نضاره - علاج مسام - تنشيط الدوره الدموية)","price":1500},
                          {"name":"derma booster hair فراغات صغيرة","price":1000},
                          {"name":"derma booster hair فراغات كبيرة","price":1500}]';
  clean public.pricing_services%rowtype; lst uuid; n int; x jsonb; sid uuid; code text; ids jsonb := '[]'; pkg uuid; lines jsonb := '[]'; v int;
begin
  if exists (select 1 from clinic_prices.audit where action = 'cosmetic_sessions' and details->>'migration' = '20261216310000') then
    raise notice 'cosmetic sessions already added — nothing to do'; return; end if;
  if actor is null then raise exception 'no actor'; end if;
  select * into clean from public.pricing_services where booking_code = '0001276' and active;
  if clean.id is null or clean.base_price <> 800 then raise exception 'خدمة التنظيف العلاجي 0001276 مش بسعر 800 زي ما اتشيكت'; end if;
  if exists (select 1 from public.pricing_services s, jsonb_array_elements(svc) e where s.name = e->>'name')
     or exists (select 1 from public.pricing_packages where name = '6 جلسات تنظيف بشرة علاجية') then
    raise exception 'خدمة أو باكج بنفس الاسم موجودة — راجعها'; end if;
  select count(*), min(id::text)::uuid into n, lst from clinic_prices.lists where list_kind = 'center' and contract_id is null and status = 'active' and deleted_at is null;
  if n <> 1 then raise exception 'لازم قائمة أسعار مركز نشطة واحدة بالظبط (لقيت %)', n; end if;

  for x in select * from jsonb_array_elements(svc) loop
    select lpad((max(booking_code::bigint) + 1)::text, 7, '0') into code from public.pricing_services where booking_code ~ '^[0-9]{7}$';
    insert into public.pricing_services(name, category, base_price, supplies_used, profit_margin_percent, active, booking_enabled, canonical_unit,
                                        created_by, booking_code, booking_department, booking_minutes, booking_requires_device)
    values (x->>'name', clean.category, (x->>'price')::numeric, '[]', 0, true, true, '', actor, code, clean.booking_department, 45, false)
    returning id into sid;
    insert into clinic_prices.items(list_id, service_id, fixed_price, notes)
    values (lst, sid, (x->>'price')::numeric, 'شامل المستلزمات — ملف التجميل 2026-12-16');
    ids := ids || jsonb_build_object('service_id', sid, 'name', x->>'name', 'code', code, 'price', (x->>'price')::numeric);
  end loop;

  for v in 1..6 loop lines := lines || jsonb_build_object('service_id', clean.id, 'quantity', 1, 'visit_no', v); end loop;
  insert into public.pricing_packages(name, services_included, profit_margin_percent, active, created_by, booking_enabled, booking_visits,
                                      booking_validity_days, booking_terms, booking_fixed_price, booking_min_first_percent)
  values ('6 جلسات تنظيف بشرة علاجية', lines, 0, true, actor, true, 6, 90,
          '6 جلسات تنظيف بشرة علاجية لمدة 3 شهور — 4000 بدلًا من 4800 — شامل المستلزمات', 4000, 25)
  returning id into pkg;
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'pricing_packages' and column_name = 'booking_validity_months') then
    execute 'update public.pricing_packages set booking_validity_months = 3 where id = $1' using pkg;
  end if;

  insert into clinic_prices.audit(actor_id, action, list_id, details)
  values (actor, 'cosmetic_sessions', lst, jsonb_build_object('migration', '20261216310000', 'services', ids, 'package_id', pkg,
          'note', 'ملف التجميل — المالك 2026-12-16 (45 دقيقة، شامل المستلزمات)'));
  raise notice 'cosmetic: services %, package %', ids, pkg;
end $$;
-- <<< body <<<
select 'new' part, x->>'code' code, x->>'name' name, x->>'price' price, '45 min, supplies included, center list item' how
  from clinic_prices.audit a, jsonb_array_elements(a.details->'services') x where a.action = 'cosmetic_sessions';
select 'new package' part, p.name, p.booking_fixed_price, p.booking_visits, p.booking_validity_days, p.booking_min_first_percent
  from public.pricing_packages p where p.name = '6 جلسات تنظيف بشرة علاجية';
do $$
declare a clinic_prices.audit%rowtype; ws uuid; rec_u uuid := gen_random_uuid(); rec uuid; snap jsonb; nt text; pkg uuid;
begin
  select * into a from clinic_prices.audit where action = 'cosmetic_sessions' and details->>'migration' = '20261216310000';
  pkg := (a.details->>'package_id')::uuid;
  insert into cs_result(step, ok, note) values ('01 three new services: 1500 / 1000 / 1500, 45 min, dept of 0001276, no supplies',
    (select count(*) = 3 and bool_and(s.booking_minutes = 45 and s.booking_enabled and jsonb_array_length(s.supplies_used) = 0
            and s.booking_department = (select booking_department from public.pricing_services where booking_code = '0001276'))
            and sum(s.base_price) = 4000 from public.pricing_services s where s.id in (select (x->>'service_id')::uuid from jsonb_array_elements(a.details->'services') x)), null);
  insert into cs_result(step, ok, note) values ('02 their items on the ACTIVE center list, resolve = the price today',
    (select bool_and((clinic_prices.resolve((x->>'service_id')::uuid, (x->>'price')::numeric, (now() at time zone 'Africa/Cairo')::date)->>'price')::numeric = (x->>'price')::numeric)
       from jsonb_array_elements(a.details->'services') x), null);
  insert into cs_result(step, ok, note) values ('03 package: 6 visits × 0001276, fixed 4000, 90 days, first 25%',
    (select p.booking_fixed_price = 4000 and p.booking_visits = 6 and p.booking_validity_days = 90 and p.booking_min_first_percent = 25
            and jsonb_array_length(p.services_included) = 6 from public.pricing_packages p where p.id = pkg), null);
  for ws in select id from clinic_reception.workspaces where mode = 'live' loop perform clinic_reception.sync_catalog(ws); end loop;
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.created_at limit 1;
  insert into cs_result(step, ok, note) values ('04 reception copies of the 3 services at their prices, 45 min',
    (select count(*) = 3 and bool_and(rs.minutes = 45) from clinic_reception.services rs
      join jsonb_array_elements(a.details->'services') x on rs.pricing_service_id = (x->>'service_id')::uuid and rs.price = (x->>'price')::numeric
     where rs.workspace_id = ws and rs.active), null);
  insert into cs_result(step, ok, note) values ('05 reception package template at 4000, 6 visits, 6 lines',
    exists (select 1 from clinic_reception.package_templates t where t.workspace_id = ws and t.active and t.pricing_package_id = pkg and t.price = 4000 and t.visits = 6
             and (select count(*) from clinic_reception.template_lines l where l.template_id = t.id) = 6),
    (select string_agg(ci.detail, ' | ') from clinic_reception.catalog_issues ci where ci.workspace_id = ws and (ci.source_id = pkg or ci.source_id in (select (x->>'service_id')::uuid from jsonb_array_elements(a.details->'services') x))));
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (rec_u, 'authenticated', 'authenticated', 'cs-rec-dryrun-' || left(rec_u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (rec_u, 'cs-rec-dryrun-' || left(rec_u::text, 8) || '@invalid.test', 'تجربة استقبال تجميل (rollback)', 'reception', true) returning id into rec;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, rec, array['view', 'book']);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_u::text, true);
  begin
    execute 'set local role authenticated';
    snap := public.clinic_reception_snapshot(ws, (now() at time zone 'Africa/Cairo')::date, (now() at time zone 'Africa/Cairo')::date);
    execute 'reset role';
  exception when others then execute 'reset role'; nt := sqlerrm; end;
  insert into cs_result(step, ok, note) values ('06 a reception login finds the 3 new services in «تشغيل اليوم»',
    (select count(*) = 3 from jsonb_array_elements(coalesce(snap->'services', '[]')) s where s->>'code' in (select x->>'code' from jsonb_array_elements(a.details->'services') x)), nt);
  insert into cs_result(step, ok, note) values ('07 … and the 6-session package',
    exists (select 1 from jsonb_array_elements(coalesce(snap->'package_templates', snap->'templates', '[]')) t where t->>'name' = '6 جلسات تنظيف بشرة علاجية'),
    coalesce(nt, 'keys: ' || (select string_agg(k, ',') from jsonb_object_keys(coalesce(snap, '{}')) k where k ~ 'templ|pack')));
end $$;
-- report only: does Dr Kholoud's contract (EMP-000006) cover the new codes? (expected: no — needs an accountant + FM contract line)
select 'kholoud covers' part, x->>'code' code, x->>'name' name,
       exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = 'EMP-000006' and c.status = 'active'
                and (c.service_scope = x->>'code' or c.service_scope = 'قسم:' || (select booking_department from public.pricing_services where booking_code = '0001276'))) covered
  from clinic_prices.audit a, jsonb_array_elements(a.details->'services') x where a.action = 'cosmetic_sessions';
select n, step, case when ok then 'PASS' else 'FAIL' end result, note from cs_result order by n;
rollback;
