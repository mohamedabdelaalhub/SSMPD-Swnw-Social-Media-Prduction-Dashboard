-- Live dry run of 20270103440000_cosmetic_sessions (DRAFT). ONE transaction ending in ROLLBACK: nothing is kept, no message leaves. As postgres.
-- First the file as it is: it must refuse, because the answers are not in yet. Then the same body with TRIAL answers (the 16 December figures, start day today:
-- they are not a decision), the catalogue is re-synced as the first read does, and a throwaway reception login must find the services and the package.
-- Expected: 10 PASS rows.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '60s';
create temp table cs_result(n serial, step text, ok boolean, note text) on commit drop;
create temp table cs_real on commit drop as select (select count(*) from public.pricing_services) s, (select count(*) from public.pricing_packages) p, (select count(*) from clinic_prices.items) i,
  (select coalesce(sum(hashtext(x::text)::bigint), 0) from clinic_prices.items x) ih, (select coalesce(sum(hashtext((x.id, x.base_price, x.name)::text)::bigint), 0) from public.pricing_services x) sh;
do $chk$ begin
  execute $file$
set local lock_timeout = '3s';
do $$
declare
  answers constant jsonb := '{"start_day": null, "carboxy": null, "hair_small": null, "hair_large": null, "package_price": null, "first_percent": null, "validity_days": null, "minutes": null}';
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  svc jsonb; clean public.pricing_services%rowtype; lst uuid[]; l uuid; x jsonb; sid uuid; code text; ids jsonb := '[]'; pkg uuid; lines jsonb := '[]'; v int; d date; single numeric; missing text;
  today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if exists (select 1 from clinic_prices.audit where action = 'cosmetic_sessions') then raise notice 'cosmetic sessions already added: nothing to do'; return; end if;
  select string_agg(k, '، ' order by k) into missing from jsonb_each(answers) a(k, val) where val = 'null'::jsonb;
  if missing is not null then raise exception 'الملف ده مسودة: مستني رد المدير المالي والمدير الطبي على: %', missing; end if;
  d := (answers->>'start_day')::date;
  if today < d then raise exception 'يبدأ يوم %', d; end if;
  if actor is null then raise exception 'مفيش حساب يتسجل بيه'; end if;
  svc := jsonb_build_array(jsonb_build_object('name', 'كاربوكسي (تنضيف عميق - نضاره - علاج مسام - تنشيط الدوره الدموية)', 'price', answers->'carboxy'),
    jsonb_build_object('name', 'derma booster hair فراغات صغيرة', 'price', answers->'hair_small'), jsonb_build_object('name', 'derma booster hair فراغات كبيرة', 'price', answers->'hair_large'));
  select * into clean from public.pricing_services where booking_code = '0001276' and active;
  if clean.id is null then raise exception 'خدمة التنظيف العلاجي 0001276 مش موجودة'; end if;
  if exists (select 1 from public.pricing_services s, jsonb_array_elements(svc) e where s.name = e->>'name') or exists (select 1 from public.pricing_packages where name = '6 جلسات تنظيف بشرة علاجية') then
    raise exception 'خدمة أو باكج بنفس الاسم موجودة — راجعها'; end if;
  select array_agg(c.id order by c.valid_from) into lst from clinic_prices.lists c where c.list_kind = 'center' and c.contract_id is null and c.status = 'active' and c.deleted_at is null and c.valid_to >= d;
  if lst is null or not exists (select 1 from clinic_prices.lists c where c.id = any(lst) and c.valid_from <= today) then raise exception 'مفيش قائمة أسعار مركز سارية'; end if;
  select i.fixed_price into single from clinic_prices.items i join clinic_prices.lists c on c.id = i.list_id where i.list_id = any(lst) and i.service_id = clean.id and c.valid_from <= today order by c.valid_from desc limit 1;
  single := coalesce(single, clean.base_price);
  if (answers->>'package_price')::numeric >= 6 * single then raise exception 'الباكج (%) مش أوفر من 6 جلسات منفصلة (%)', answers->>'package_price', 6 * single; end if;

  for x in select * from jsonb_array_elements(svc) loop
    select lpad((max(booking_code::bigint) + 1)::text, 7, '0') into code from public.pricing_services where booking_code ~ '^[0-9]{7}$';
    insert into public.pricing_services(name, category, base_price, supplies_used, profit_margin_percent, active, booking_enabled, canonical_unit,
                                        created_by, booking_code, booking_department, booking_minutes, booking_requires_device)
    values (x->>'name', clean.category, (x->>'price')::numeric, '[]', 0, true, true, '', actor, code, clean.booking_department, (answers->>'minutes')::int, false)
    returning id into sid;
    foreach l in array lst loop
      insert into clinic_prices.items(list_id, service_id, fixed_price, notes) values (l, sid, (x->>'price')::numeric, 'شامل المستلزمات — ملف التجميل 2026-12-16');
    end loop;
    ids := ids || jsonb_build_object('service_id', sid, 'name', x->>'name', 'code', code, 'price', (x->>'price')::numeric);
  end loop;

  for v in 1..6 loop lines := lines || jsonb_build_object('service_id', clean.id, 'quantity', 1, 'visit_no', v); end loop;
  insert into public.pricing_packages(name, services_included, profit_margin_percent, active, created_by, booking_enabled, booking_visits,
                                      booking_validity_days, booking_terms, booking_fixed_price, booking_min_first_percent, booking_sell_from)
  values ('6 جلسات تنظيف بشرة علاجية', lines, 0, true, actor, true, 6, (answers->>'validity_days')::int,
          '6 جلسات تنظيف بشرة علاجية — شامل المستلزمات — صالح ' || (answers->>'validity_days') || ' يوم', (answers->>'package_price')::numeric, (answers->>'first_percent')::numeric, d)
  returning id into pkg;

  insert into clinic_prices.audit(actor_id, action, list_id, details)
  values (actor, 'cosmetic_sessions', lst[1], jsonb_build_object('migration', '20270103440000', 'services', ids, 'package_id', pkg, 'lists', to_jsonb(lst), 'answers', answers));
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
$file$;
  insert into cs_result(step, ok, note) values ('01 without the answers the file refuses', false, 'IT RAN');
exception when others then insert into cs_result(step, ok, note) values ('01 without the answers the file refuses', sqlerrm like 'الملف ده مسودة%', sqlerrm); end $chk$;
-- >>> body with trial answers >>>
set local lock_timeout = '3s';
do $$
declare
  answers constant jsonb := jsonb_build_object('start_day', (now() at time zone 'Africa/Cairo')::date, 'carboxy', 1500, 'hair_small', 1000, 'hair_large', 1500, 'package_price', 4000, 'first_percent', 25, 'validity_days', 90, 'minutes', 45);   -- TRIAL answers
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  svc jsonb; clean public.pricing_services%rowtype; lst uuid[]; l uuid; x jsonb; sid uuid; code text; ids jsonb := '[]'; pkg uuid; lines jsonb := '[]'; v int; d date; single numeric; missing text;
  today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if exists (select 1 from clinic_prices.audit where action = 'cosmetic_sessions') then raise notice 'cosmetic sessions already added: nothing to do'; return; end if;
  select string_agg(k, '، ' order by k) into missing from jsonb_each(answers) a(k, val) where val = 'null'::jsonb;
  if missing is not null then raise exception 'الملف ده مسودة: مستني رد المدير المالي والمدير الطبي على: %', missing; end if;
  d := (answers->>'start_day')::date;
  if today < d then raise exception 'يبدأ يوم %', d; end if;
  if actor is null then raise exception 'مفيش حساب يتسجل بيه'; end if;
  svc := jsonb_build_array(jsonb_build_object('name', 'كاربوكسي (تنضيف عميق - نضاره - علاج مسام - تنشيط الدوره الدموية)', 'price', answers->'carboxy'),
    jsonb_build_object('name', 'derma booster hair فراغات صغيرة', 'price', answers->'hair_small'), jsonb_build_object('name', 'derma booster hair فراغات كبيرة', 'price', answers->'hair_large'));
  select * into clean from public.pricing_services where booking_code = '0001276' and active;
  if clean.id is null then raise exception 'خدمة التنظيف العلاجي 0001276 مش موجودة'; end if;
  if exists (select 1 from public.pricing_services s, jsonb_array_elements(svc) e where s.name = e->>'name') or exists (select 1 from public.pricing_packages where name = '6 جلسات تنظيف بشرة علاجية') then
    raise exception 'خدمة أو باكج بنفس الاسم موجودة — راجعها'; end if;
  select array_agg(c.id order by c.valid_from) into lst from clinic_prices.lists c where c.list_kind = 'center' and c.contract_id is null and c.status = 'active' and c.deleted_at is null and c.valid_to >= d;
  if lst is null or not exists (select 1 from clinic_prices.lists c where c.id = any(lst) and c.valid_from <= today) then raise exception 'مفيش قائمة أسعار مركز سارية'; end if;
  select i.fixed_price into single from clinic_prices.items i join clinic_prices.lists c on c.id = i.list_id where i.list_id = any(lst) and i.service_id = clean.id and c.valid_from <= today order by c.valid_from desc limit 1;
  single := coalesce(single, clean.base_price);
  if (answers->>'package_price')::numeric >= 6 * single then raise exception 'الباكج (%) مش أوفر من 6 جلسات منفصلة (%)', answers->>'package_price', 6 * single; end if;

  for x in select * from jsonb_array_elements(svc) loop
    select lpad((max(booking_code::bigint) + 1)::text, 7, '0') into code from public.pricing_services where booking_code ~ '^[0-9]{7}$';
    insert into public.pricing_services(name, category, base_price, supplies_used, profit_margin_percent, active, booking_enabled, canonical_unit,
                                        created_by, booking_code, booking_department, booking_minutes, booking_requires_device)
    values (x->>'name', clean.category, (x->>'price')::numeric, '[]', 0, true, true, '', actor, code, clean.booking_department, (answers->>'minutes')::int, false)
    returning id into sid;
    foreach l in array lst loop
      insert into clinic_prices.items(list_id, service_id, fixed_price, notes) values (l, sid, (x->>'price')::numeric, 'شامل المستلزمات — ملف التجميل 2026-12-16');
    end loop;
    ids := ids || jsonb_build_object('service_id', sid, 'name', x->>'name', 'code', code, 'price', (x->>'price')::numeric);
  end loop;

  for v in 1..6 loop lines := lines || jsonb_build_object('service_id', clean.id, 'quantity', 1, 'visit_no', v); end loop;
  insert into public.pricing_packages(name, services_included, profit_margin_percent, active, created_by, booking_enabled, booking_visits,
                                      booking_validity_days, booking_terms, booking_fixed_price, booking_min_first_percent, booking_sell_from)
  values ('6 جلسات تنظيف بشرة علاجية', lines, 0, true, actor, true, 6, (answers->>'validity_days')::int,
          '6 جلسات تنظيف بشرة علاجية — شامل المستلزمات — صالح ' || (answers->>'validity_days') || ' يوم', (answers->>'package_price')::numeric, (answers->>'first_percent')::numeric, d)
  returning id into pkg;

  insert into clinic_prices.audit(actor_id, action, list_id, details)
  values (actor, 'cosmetic_sessions', lst[1], jsonb_build_object('migration', '20270103440000', 'services', ids, 'package_id', pkg, 'lists', to_jsonb(lst), 'answers', answers));
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body with trial answers <<<
do $chk$
declare a clinic_prices.audit%rowtype; pkg uuid; ws uuid; rec uuid; rec_u uuid := gen_random_uuid(); snap jsonb; nt text; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  select * into a from clinic_prices.audit where action = 'cosmetic_sessions'; pkg := (a.details->>'package_id')::uuid;
  insert into cs_result(step, ok, note) values ('02 three services, 45 minutes, in the department of 0001276, no separate supplies',
    (select count(*) = 3 and bool_and(s.booking_minutes = 45 and s.booking_department = c.booking_department and s.category is not distinct from c.category and jsonb_array_length(s.supplies_used) = 0 and s.booking_enabled)
       from public.pricing_services s, public.pricing_services c where c.booking_code = '0001276' and c.active and s.id in (select (x->>'service_id')::uuid from jsonb_array_elements(a.details->'services') x)), null);
  insert into cs_result(step, ok, note) values ('03 on every center list in force today or later, at the same price',
    (select count(*) = 3 * jsonb_array_length(a.details->'lists') from clinic_prices.items i, jsonb_array_elements(a.details->'services') x where i.service_id = (x->>'service_id')::uuid and i.fixed_price = (x->>'price')::numeric
       and a.details->'lists' ? i.list_id::text), jsonb_array_length(a.details->'lists') || ' list(s)');
  insert into cs_result(step, ok, note) values ('04 the package: six visits × 0001276, sold from the start day',
    (select p.booking_fixed_price = 4000 and p.booking_visits = 6 and jsonb_array_length(p.services_included) = 6 and p.booking_sell_from = today from public.pricing_packages p where p.id = pkg), null);
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.created_at limit 1; perform clinic_reception.sync_catalog(ws);
  insert into cs_result(step, ok, note) values ('05 reception copies of the three services at their prices',
    (select count(*) = 3 and bool_and(rs.minutes = 45) from clinic_reception.services rs join jsonb_array_elements(a.details->'services') x on rs.pricing_service_id = (x->>'service_id')::uuid and rs.price = (x->>'price')::numeric
      where rs.workspace_id = ws and rs.active), null);
  insert into cs_result(step, ok, note) values ('06 the reception package: 6 visits, 6 lines',
    exists (select 1 from clinic_reception.package_templates t where t.workspace_id = ws and t.active and t.pricing_package_id = pkg and t.price = 4000 and t.visits = 6 and (select count(*) from clinic_reception.template_lines l where l.template_id = t.id) = 6),
    (select string_agg(ci.detail, ' | ') from clinic_reception.catalog_issues ci where ci.workspace_id = ws and ci.source_id = pkg));
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (rec_u, 'authenticated', 'authenticated', 'cs-' || left(rec_u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (rec_u, 'cs-' || left(rec_u::text, 8) || '@invalid.test', 'موظف تجربة تراجع', 'reception', true) returning id into rec;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, rec, array['view', 'book']);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', rec_u::text, true);
  begin execute 'set local role authenticated'; snap := public.clinic_reception_snapshot(ws, today, today); execute 'reset role'; exception when others then execute 'reset role'; nt := sqlerrm; end;
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  insert into cs_result(step, ok, note) values ('07 a reception login finds the three services and the package',
    (select count(*) = 3 from jsonb_array_elements(coalesce(snap->'services', '[]')) s where s->>'code' in (select x->>'code' from jsonb_array_elements(a.details->'services') x))
    and exists (select 1 from jsonb_array_elements(coalesce(snap->'package_templates', snap->'templates', '[]')) t where t->>'name' = '6 جلسات تنظيف بشرة علاجية'), nt);
  insert into cs_result(step, ok, note) values ('08 no old price, name or list item changed', (select r.ih = (select coalesce(sum(hashtext(x::text)::bigint), 0) from clinic_prices.items x where x.service_id not in (select (y->>'service_id')::uuid from jsonb_array_elements(a.details->'services') y))
      and r.sh = (select coalesce(sum(hashtext((x.id, x.base_price, x.name)::text)::bigint), 0) from public.pricing_services x where x.id not in (select (y->>'service_id')::uuid from jsonb_array_elements(a.details->'services') y)) from cs_real r), null);
  insert into cs_result(step, ok, note) values ('INFO how many doctors'' active contracts cover the new codes (0 = nobody may execute them yet)', true,
    (select count(distinct c.doctor_key)::text from clinic_finance.doctor_contracts c, jsonb_array_elements(a.details->'services') x where c.status = 'active' and c.service_scope in (x->>'code', 'قسم:' || (select booking_department from public.pricing_services where booking_code = '0001276' and active))));
end $chk$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$
declare a clinic_prices.audit%rowtype; sids uuid[]; pkg uuid;
begin
  select * into a from clinic_prices.audit where action = 'cosmetic_sessions' and details->>'migration' = '20270103440000';
  if a.id is null then raise exception 'الملف مش متطبق'; end if;
  select array_agg((e->>'service_id')::uuid) into sids from jsonb_array_elements(a.details->'services') e;
  pkg := (a.details->>'package_id')::uuid;
  if exists (select 1 from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id where s.pricing_service_id = any(sids))
     or exists (select 1 from clinic_reception.appointments o join clinic_reception.services s on s.id = o.service_id where s.pricing_service_id = any(sids))
     or exists (select 1 from clinic_reception.packages k join clinic_reception.package_templates t on t.id = k.template_id where t.pricing_package_id = pkg) then
    raise exception 'خدمة اتحجزت أو اتطلبت، أو الباكج اتباع — الرجوع يدوي'; end if;
  delete from clinic_reception.template_lines where template_id in (select id from clinic_reception.package_templates where pricing_package_id = pkg);
  delete from clinic_reception.package_templates where pricing_package_id = pkg;
  delete from clinic_reception.catalog_issues where source_id = any(sids) or source_id = pkg;
  delete from clinic_reception.services where pricing_service_id = any(sids);
  delete from clinic_prices.items where service_id = any(sids);
  delete from public.pricing_packages where id = pkg;
  delete from public.pricing_services where id = any(sids);
  delete from clinic_prices.audit where id = a.id;
end $$;
-- <<< rollback <<<
insert into cs_result(step, ok, note) select '09 the rollback removes exactly these rows', r.s = (select count(*) from public.pricing_services) and r.p = (select count(*) from public.pricing_packages) and r.i = (select count(*) from clinic_prices.items)
  and not exists (select 1 from clinic_prices.audit where action = 'cosmetic_sessions'), null from cs_real r;
select n, step, case when ok then 'PASS' else 'FAIL' end result, note from cs_result order by n;
rollback;
