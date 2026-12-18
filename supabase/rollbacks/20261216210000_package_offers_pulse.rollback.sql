-- Rollback of 20261216210000_package_offers_pulse: the three patched functions back to their saved text, the validity-months trigger
-- and column removed, every changed pricing package back to its saved row values (fixed price, validity days, min first %), the
-- Candela per-pulse offer lists removed, the package offer layer dropped; active templates of those packages are re-versioned by the
-- next catalogue sync. Packages already sold keep their contract price and expiry (snapshots).
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_prices.package_offers') is null then raise exception 'الملف مش متطبق'; end if;
  for r in select def from clinic_prices.package_offer_saved_defs loop execute r.def; end loop;
  update public.pricing_packages p set booking_fixed_price = (b.row_before->>'booking_fixed_price')::numeric,
         booking_validity_days = (b.row_before->>'booking_validity_days')::int,
         booking_min_first_percent = (b.row_before->>'booking_min_first_percent')::numeric
    from clinic_prices.package_offer_pkg_backup b where b.id = p.id;
  update clinic_reception.package_templates set source_fingerprint = null where active and pricing_package_id in (select id from clinic_prices.package_offer_pkg_backup);
  delete from clinic_prices.items i using clinic_prices.lists l where l.id = i.list_id and l.list_kind = 'offer' and l.name like 'عرض نبضات كانديلا 20%' and l.version = 1;
  delete from clinic_prices.audit where action = 'package_offers_pulse';
  delete from clinic_prices.lists where list_kind = 'offer' and name like 'عرض نبضات كانديلا 20%' and version = 1;
end $$;
drop trigger trg_package_validity_months on clinic_reception.packages;
drop function clinic_reception.package_validity_months();
alter table public.pricing_packages drop column booking_validity_months;
drop table clinic_prices.package_offers;
drop function clinic_prices.package_offer_price(uuid, date);
drop function clinic_prices.guard_package_offer();
drop table clinic_prices.package_offer_pkg_backup;
drop table clinic_prices.package_offer_saved_defs;
notify pgrst, 'reload schema';
commit;
