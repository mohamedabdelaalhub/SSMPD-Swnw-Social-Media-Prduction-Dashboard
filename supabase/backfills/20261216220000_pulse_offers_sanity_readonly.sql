-- READ-ONLY sanity check after 20261216210000_package_offers_pulse went live: what reception sells TODAY. Ends in ROLLBACK.
-- Expected in December 2026: the 4 Candela pulse packages at 450 / 1350 / 2200 / 4300 (offer), normal fixed 800 / 2250 / 3500 / 6500;
-- the Candela per-pulse service at 0.50 (offer); the 15 area packages at the sheet prices.
begin;
set transaction read only;
select 'package today' part, p.name, p.booking_fixed_price normal_price,
       clinic_prices.package_offer_price(p.id, clinic_reception.today()) offer_today,
       (select string_agg(w.mode || ':' || t.price || ' v' || t.version || case when t.source_fingerprint is null then ' (not re-synced yet)' else '' end, ', ')
          from clinic_reception.package_templates t join clinic_reception.workspaces w on w.id = t.workspace_id
         where t.pricing_package_id = p.id and t.active) reception_templates,
       p.booking_validity_months months, p.booking_min_first_percent first_pct
  from public.pricing_packages p where p.id in (select pricing_package_id from clinic_prices.package_offers)
 order by p.booking_fixed_price;
select 'per pulse today' part, s.booking_code, clinic_prices.resolve(s.id, s.base_price, clinic_reception.today()) resolved
  from public.pricing_services s where s.booking_code = '0001228';
select 'area packages' part, p.name, p.booking_fixed_price,
       (select string_agg(t.price::text, ',') from clinic_reception.package_templates t where t.pricing_package_id = p.id and t.active) reception
  from public.pricing_packages p where p.active and p.name ~ 'كانديلا' and p.name ~ '3 جلسات' order by p.name;
rollback;
