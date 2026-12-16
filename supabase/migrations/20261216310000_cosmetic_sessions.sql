-- Cosmetic sessions from the owner's staff sheet (2026-12-16 via main 9; answers: 45 minutes, supplies included in the price, performed
-- by Dr Kholoud Shaltout, «٦ جلسات تنضيف علاجي بـ٤٠٠٠ اعمله مفيش مشكلة ك باكيدج»). Data only — no function / table changes.
--   1. three NEW center services (category / booking department = that of 0001276 «جلسة تنظيف بشرة علاجية», 45 minutes, supplies
--      included = no separate supplies, margin 0), next free booking codes, with an item on the ACTIVE center list at the same price:
--        كاربوكسي (تنضيف عميق - نضاره - علاج مسام - تنشيط الدوره الدموية)  1500
--        derma booster hair فراغات صغيرة                                    1000
--        derma booster hair فراغات كبيرة                                    1500
--   2. the package «6 جلسات تنظيف بشرة علاجية» = 6 visits × 0001276 (one each), fixed 4000 (instead of 6 × 800 = 4800), validity
--      3 months (booking_validity_months = 3 when that column exists — #1510 — and 90 days either way), first payment 25 % (the
--      default; OWNER QUESTION), terms from the sheet.
--   NOT here: «باكدج كاربوكسي + dermapen» 1500 (OWNER QUESTION: which dermapen service); Dr Kholoud's doctor contract for the three new
--   codes (her contract covers 0001276 already; the new codes need a contract line filed by an accountant and approved by the financial
--   manager — until then a doctor provider cannot execute them).
-- Guards: stops if a service / package of the same name exists, if 0001276 is not the 800 cleaning service, or if there is not exactly
-- one active center list. Idempotent (audit marker). Rollback removes exactly these rows (refused once any was ordered / sold).
-- Rollback: supabase/rollbacks/20261216310000_cosmetic_sessions.rollback.sql. Live dry-run: tests/cosmetic-sessions-live-rollback.sql
begin;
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
commit;
