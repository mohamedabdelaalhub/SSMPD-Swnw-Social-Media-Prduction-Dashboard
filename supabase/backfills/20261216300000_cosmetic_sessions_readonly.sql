-- READ-ONLY lookup for the cosmetic sessions file (owner's staff sheet via main 9, 2026-12-16): carboxy 1500, derma booster hair
-- small 1000 / large 1500, package «كاربوكسي + dermapen» 1500, «6 جلسات تنضيف علاجي» 4000 (instead of 4800 = 6 × 800), 45 minutes,
-- supplies included, Dr Kholoud Shaltout. No writes; ends in ROLLBACK. No patient data.
begin;
set transaction read only;
-- 1. candidate services (name match, Arabic letters normalised) with today's price
select 'service' part, s.booking_code, s.name, s.category, s.booking_department, s.booking_minutes, s.base_price,
       clinic_prices.resolve(s.id, s.base_price, (now() at time zone 'Africa/Cairo')::date)->>'price' price_today, s.active, s.booking_enabled,
       jsonb_array_length(coalesce(s.supplies_used, '[]')) supplies, s.profit_margin_percent
  from public.pricing_services s
 where translate(lower(s.name), 'أإآةى', 'اااهي') ~ '(كاربوكس|كربوكس|carbox|derma ?booster|ديرما|dermapen|ديرمابن|تنضيف|تنظيف|نضار|hydra|هيدرا)'
 order by s.active desc, s.category, s.name;
-- 2. candidate packages
select 'package' part, p.name, p.booking_fixed_price, p.booking_visits, p.booking_validity_days, p.booking_min_first_percent, p.active, p.booking_enabled,
       (select string_agg(coalesce(s.booking_code, '?') || '×' || (e->>'quantity') || '@v' || (e->>'visit_no'), ', ') from jsonb_array_elements(p.services_included) e
          left join public.pricing_services s on s.id::text = e->>'service_id') lines
  from public.pricing_packages p
 where translate(lower(p.name), 'أإآةى', 'اااهي') ~ '(كاربوكس|كربوكس|carbox|derma|ديرما|تنضيف|تنظيف|نضار)'
 order by p.active desc, p.name;
-- 3. is booking_validity_months there yet (#1510)?
select 'validity_months column' part, exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'pricing_packages' and column_name = 'booking_validity_months') present;
-- 4. Dr Kholoud Shaltout: reception provider(s), HR person, finance doctor contracts and what they cover
select 'provider' part, pr.id, pr.name, pr.doctor_key, pr.department, pr.active, w.mode
  from clinic_reception.providers pr join clinic_reception.workspaces w on w.id = pr.workspace_id
 where translate(pr.name, 'أإآةى', 'اااهي') ~ 'خلود' order by w.mode, pr.name;
select 'contract' part, c.doctor_key, c.service_scope, c.status, c.rate, c.valid_from, c.valid_to,
       (select string_agg(s.booking_code || ' ' || s.name, ' | ') from public.pricing_services s
         where s.active and (s.booking_code = c.service_scope or ('قسم:' || s.booking_department) = c.service_scope)
           and translate(lower(s.name), 'أإآةى', 'اااهي') ~ '(كاربوكس|كربوكس|carbox|derma ?booster|ديرما|dermapen|تنضيف|تنظيف)') covers_candidates
  from clinic_finance.doctor_contracts c
 where c.doctor_key in (select pr.doctor_key from clinic_reception.providers pr where translate(pr.name, 'أإآةى', 'اااهي') ~ 'خلود' and pr.doctor_key is not null)
 order by c.status, c.service_scope;
-- 5. the departments those services sit in, and which doctors' contracts cover them (to see who else performs them)
select 'dept coverage' part, s.booking_department, c.doctor_key, c.status, max(c.rate) rate, count(*) services
  from public.pricing_services s join clinic_finance.doctor_contracts c on c.status = 'active' and (c.service_scope = s.booking_code or c.service_scope = 'قسم:' || s.booking_department)
 where s.active and translate(lower(s.name), 'أإآةى', 'اااهي') ~ '(كاربوكس|كربوكس|carbox|derma ?booster|ديرما|dermapen|تنضيف|تنظيف)'
 group by 1, 2, 3, 4 order by 2, 3;
rollback;
