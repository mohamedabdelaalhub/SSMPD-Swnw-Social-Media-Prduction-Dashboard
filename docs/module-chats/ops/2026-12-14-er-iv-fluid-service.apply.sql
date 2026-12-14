-- New reception service «تركيب محلول غير شامل المستلزمات» — «الطوارئ», 150 EGP. Owner typed 2026-12-14 (via main 9). Reception asked for it.
-- Supplies are billed separately, so there is no stock recipe and no device.
-- Built the way the price screen / CBC (20261201010000) did it, on the template «تركيب أنبوبة حنجرية (غير شامل المستلزمات)»:
--   * public.pricing_services: same category, unit, booking department and minutes as the template; base 150, margin 0, no supplies,
--     booking enabled, booking code = the next free 7-digit code;
--   * clinic_prices.items: an item in the active center list at 150, only when the template is listed there (same section);
--   * a check that clinic_prices.resolve prices it at exactly 150;
--   * the audit / record row clinic_prices.audit (action 'add_service', details.op), which the rollback reads.
-- Reception is NOT written here. clinic_reception.sync_catalog (run by the snapshot / command on the next screen load) creates the versioned
-- live service. Its «مين نفّذ الخدمة؟» nursing flag comes from the name rule, and the «التمريض» unit serves ER services (20261203010000).
-- Idempotent: it stops if the service exists and does nothing on a re-run.
-- Rollback: 2026-12-14-er-iv-fluid-service.rollback.sql
begin;
set local lock_timeout = '5s';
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
commit;
