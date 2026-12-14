-- DRY-RUN (ends in ROLLBACK) of 2026-12-14-er-iv-fluid-service.apply.sql: the SAME block, then the reception sync of the live workspace, then checks.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '120s';
create temp table res(n serial, chk text, ok boolean, detail text) on commit drop;
do $$
declare
  new_name constant text := 'تركيب محلول غير شامل المستلزمات';
  new_price constant numeric := 150;   -- المالك 2026-12-14 (عن طريق الشات الرئيسي 9): ١٥٠ جنيه، المستلزمات بتتحاسب لوحدها
  op constant text := '2026-12-14-er-iv-fluid-service';
  today date := (now() at time zone 'Africa/Cairo')::date;
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  t public.pricing_services%rowtype; cl clinic_prices.lists%rowtype; ti clinic_prices.items%rowtype; nt int; sid uuid; code text; q jsonb; item_added boolean := false;
begin
  if actor is null then raise exception 'no actor for the audit'; end if;
  if exists (select 1 from clinic_prices.audit where action = 'add_service' and details->>'op' = op) then
    raise notice 'already added by %, nothing to do', op; return;
  end if;
  if exists (select 1 from public.pricing_services where translate(name, 'أإآةى', 'اااهي') like '%تركيب محلول%') then
    raise exception 'a service named «تركيب محلول…» already exists — stop and review';
  end if;
  -- the template: «تركيب أنبوبة حنجرية (غير شامل المستلزمات)» of «الطوارئ»
  select count(*) into nt from public.pricing_services s where s.active and s.booking_enabled
     and translate(s.name, 'أإآةى', 'اااهي') like '%انبوب%حنجري%' and translate(coalesce(s.booking_department, ''), 'أإآ', 'ااا') like '%طوارئ%';
  if nt <> 1 then raise exception 'expected exactly one template «أنبوبة حنجرية» in الطوارئ, found %', nt; end if;
  select * into t from public.pricing_services s where s.active and s.booking_enabled
     and translate(s.name, 'أإآةى', 'اااهي') like '%انبوب%حنجري%' and translate(coalesce(s.booking_department, ''), 'أإآ', 'ااا') like '%طوارئ%';
  select lpad((max(booking_code::bigint) + 1)::text, 7, '0') into code from public.pricing_services where booking_code ~ '^[0-9]{7}$';
  -- the pricing service: same category / unit / booking department / minutes as the template; no supplies, no device, no margin
  insert into public.pricing_services(name, category, base_price, supplies_used, profit_margin_percent, active, booking_enabled, canonical_unit, created_by,
                                      booking_code, booking_department, booking_minutes, booking_requires_device)
  values (new_name, t.category, new_price, '[]', 0, true, true, t.canonical_unit, actor, code, t.booking_department, t.booking_minutes, false)
  returning id into sid;
  -- the center price list: listed like the template when the template is listed (same section), at 150
  select * into cl from clinic_prices.lists where status = 'active' and contract_id is null and today between valid_from and valid_to order by valid_from desc limit 1;
  if cl.id is null then raise exception 'no active center price list for the audit row'; end if;
  select * into ti from clinic_prices.items where list_id = cl.id and service_id = t.id;
  if ti.id is not null then
    insert into clinic_prices.items(list_id, service_id, fixed_price, section_id, notes, source_ref)
    values (cl.id, sid, new_price, ti.section_id, 'خدمة جديدة — قرار المالك 2026-12-14', jsonb_build_object('op', op));
    item_added := true;
  end if;
  q := clinic_prices.resolve(sid, new_price, today);
  if (q->>'price')::numeric <> new_price then raise exception 'the center list prices it at % (not %) — review the list first', q->>'price', new_price; end if;
  insert into clinic_prices.audit(actor_id, action, list_id, details)
  values (actor, 'add_service', cl.id, jsonb_build_object('op', op, 'service_id', sid, 'code', code, 'name', new_name, 'price', new_price,
          'department', t.booking_department, 'minutes', t.booking_minutes, 'category', t.category, 'template_id', t.id, 'template_code', t.booking_code,
          'list_item_added', item_added, 'resolve', q));
  raise notice '% : % (code %, %, % min) at % — list item %', op, new_name, code, t.booking_department, t.booking_minutes, new_price, item_added;
end $$;
do $post$
declare a clinic_prices.audit%rowtype; ws uuid; s clinic_reception.services%rowtype; tpl clinic_reception.services%rowtype; nurse uuid; iss text; i0 int; i1 int;
begin
  select * into a from clinic_prices.audit where action = 'add_service' and details->>'op' = '2026-12-14-er-iv-fluid-service';
  insert into res(chk, ok, detail) values ('01 pricing service + audit row', a.id is not null, coalesce(a.details::text, 'missing'));
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id is not distinct from public.default_branch_id() order by created_at limit 1;
  select count(*) into i0 from clinic_reception.catalog_issues where workspace_id = ws;
  perform clinic_reception.sync_catalog(ws);
  select count(*) into i1 from clinic_reception.catalog_issues where workspace_id = ws and source_id is distinct from (a.details->>'service_id')::uuid;
  select * into s from clinic_reception.services where workspace_id = ws and pricing_service_id = (a.details->>'service_id')::uuid and active;
  select * into tpl from clinic_reception.services where workspace_id = ws and pricing_service_id = (a.details->>'template_id')::uuid and active;
  select detail into iss from clinic_reception.catalog_issues where workspace_id = ws and source_id = (a.details->>'service_id')::uuid limit 1;
  insert into res(chk, ok, detail) values ('02 live reception service after sync: 150, الطوارئ, template minutes, no recipe / device',
    s.id is not null and s.price = 150 and s.department = tpl.department and s.minutes = tpl.minutes and s.bom = '[]'::jsonb and not s.requires_device,
    coalesce(iss, jsonb_build_object('code', s.code, 'v', s.version, 'price', s.price, 'dept', s.department, 'min', s.minutes, 'nursing', s.nursing)::text));
  insert into res(chk, ok, detail) values ('03 «مين نفّذ الخدمة؟» asks for the nurse (nursing flag)', coalesce(s.nursing, false), coalesce(s.nursing::text, '-'));
  select p.id into nurse from clinic_reception.providers p where p.workspace_id = ws and p.active and p.department = 'التمريض' order by p.name limit 1;
  insert into res(chk, ok, detail) values ('04 the «التمريض» unit serves it (booking / order / execute gate)',
    nurse is not null and clinic_reception.provider_serves_code(nurse, 'الطوارئ', s.code), coalesce(nurse::text, 'no التمريض provider'));
  insert into res(chk, ok, detail) values ('05 no new catalog issue on other services', i1 <= i0, i0 || ' → ' || i1);
end $post$;
insert into res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 5, count(*) filter (where ok) || '/' || count(*) from res;
select n, chk, ok, detail from res order by n;
rollback;
