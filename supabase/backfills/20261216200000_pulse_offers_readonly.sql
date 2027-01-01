-- READ-ONLY: what exists today for laser pulse packages and offers (Main 9 / owner 2026-12-16 «العرض شغال الشهر كله — العروض علي الباقات —
-- المواسم كلها نفس السعر»). No writes; ends in ROLLBACK. Run before the design is chosen.
begin;
set transaction read only;
-- 1. pulse services (per-pulse price) and their current resolved price
select 'pulse service' part, lp.service_code, s.id, s.name, s.base_price, s.active, s.booking_enabled,
       clinic_prices.resolve(s.id, s.base_price, (now() at time zone 'Africa/Cairo')::date)->>'price' price_today,
       clinic_prices.resolve(s.id, s.base_price, (now() at time zone 'Africa/Cairo')::date)->>'source' source_today
  from clinic_reception.laser_pulse_services lp left join public.pricing_services s on s.booking_code = lp.service_code
 order by 2;
-- 2. pricing packages built on a pulse service
select 'pulse package' part, p.id, p.name, p.active, p.booking_enabled, p.booking_fixed_price, p.profit_margin_percent, p.booking_validity_days,
       p.booking_visits, p.booking_sell_from, p.booking_sell_until, p.booking_min_first_percent, p.conditional_offer, p.services_included
  from public.pricing_packages p
 where exists (select 1 from jsonb_array_elements(p.services_included) e join public.pricing_services s on s.id::text = e->>'service_id'
                join clinic_reception.laser_pulse_services lp on lp.service_code = s.booking_code)
    or p.name ~ '(نبض|كانديلا|candela)'
 order by p.name;
-- 3. their active reception templates (price actually sold) per live workspace
select 'template' part, w.mode, t.code, t.name, t.version, t.price, t.validity_days, t.sell_from, t.sell_until, t.min_first_percent, t.active
  from clinic_reception.package_templates t join clinic_reception.workspaces w on w.id = t.workspace_id
 where t.active and t.pricing_package_id in (select p.id from public.pricing_packages p where p.name ~ '(نبض|كانديلا|candela)'
          or exists (select 1 from jsonb_array_elements(p.services_included) e join public.pricing_services s on s.id::text = e->>'service_id'
                      join clinic_reception.laser_pulse_services lp on lp.service_code = s.booking_code))
 order by w.mode, t.name;
-- 4. offer lists today (any) and whether any prices a pulse service
select 'offer list' part, l.id, l.name, l.status, l.valid_from, l.valid_to,
       (select count(*) from clinic_prices.items i where i.list_id = l.id) items,
       (select string_agg(s.booking_code || '=' || i.fixed_price, ', ') from clinic_prices.items i join public.pricing_services s on s.id = i.service_id
         join clinic_reception.laser_pulse_services lp on lp.service_code = s.booking_code where i.list_id = l.id) pulse_items
  from clinic_prices.lists l where l.list_kind = 'offer' and l.deleted_at is null order by l.valid_from;
-- 5. packages sold so far on these (count / last sale) — no patient data
select 'sold' part, t.name, count(*) sold, max(k.purchased_at)::date last_sale, min(k.contract_price) min_price, max(k.contract_price) max_price
  from clinic_reception.packages k join clinic_reception.package_templates t on t.id = k.template_id
 where t.pricing_package_id in (select p.id from public.pricing_packages p where p.name ~ '(نبض|كانديلا|candela)')
 group by t.name order by t.name;
-- 6. laser 3-session packages: any offer-like data (to confirm «العروض علي الباقات» = pulse packages only)
select 'laser package' part, p.name, p.booking_fixed_price, p.booking_sell_from, p.booking_sell_until
  from public.pricing_packages p where p.active and p.name ~ 'ليزر' and p.name !~ '(نبض|كانديلا|candela)' order by p.name;
-- 7. laser single-session services (per area) with today's price — to compare with the staff sheet (موستاج 50, وجه 150, …, جسم كامل 2400)
select 'laser session' part, s.booking_code, s.name, s.category, s.base_price, s.active,
       clinic_prices.resolve(s.id, s.base_price, (now() at time zone 'Africa/Cairo')::date)->>'price' price_today,
       clinic_prices.resolve(s.id, s.base_price, (now() at time zone 'Africa/Cairo')::date)->>'source' source_today
  from public.pricing_services s
 where s.active and (s.name ~ '(ليزر|كانديلا|candela|laser)' or s.category ~ '(ليزر|جلدية)')
   and s.booking_code not in (select service_code from clinic_reception.laser_pulse_services)
 order by s.category, s.name;
rollback;
