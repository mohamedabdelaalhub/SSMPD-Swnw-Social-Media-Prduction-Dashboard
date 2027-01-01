-- DRAFT, NOT TO BE APPLIED YET: cosmetic sessions and the 6-session cleaning package (owner 2026-12-16). Data only; no function or table changes.
-- The file REFUSES to run until the open answers below (the line «answers») are filled in from the financial manager and the medical director:
-- docs/owner-decisions/02-work-and-accounts/2026-12-16-cosmetic-sessions.md lists every question with a proposed answer.
-- What was approved on 16 December: three new services (1,500 / 1,000 / 1,500), supplies inside the price, 45 minutes, and a package of six therapeutic
-- cleaning sessions for 4,000 (six single ones were 4,800 then).
-- What changed since: from 16 January 2027 the 2027 price list is in force (the whole list moved), and until 15 January the New Year offer takes half off the whole
-- skin and beauty department, so a package at 4,000 would cost MORE than six single sessions in the offer. Hence no price is guessed here.
--   1. three services: category and booking department of 0001276, 45 minutes, no separate supplies, the next free booking codes, and an item on EVERY center
--      list that is in force on the start day or later.
--   2. the package: six visits × 0001276, the price / first payment / validity of the answers, sold from the start day.
-- NOT here: «كاربوكسي + dermapen» (which dermapen is not answered) and the performer's contract for the three new codes (accountant files, financial manager approves).
-- Guards: answers complete · start day reached · same names absent · 0001276 there · the package is really cheaper than six single sessions on the start day.
-- Runs once (audit marker). Rollback removes exactly these rows, refused once any was ordered or sold.
-- Rollback: supabase/rollbacks/20270103440000_cosmetic_sessions.rollback.sql · Live dry-run: tests/cosmetic-sessions-live-rollback.sql
begin;
-- >>> body >>>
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
-- <<< body <<<
commit;
