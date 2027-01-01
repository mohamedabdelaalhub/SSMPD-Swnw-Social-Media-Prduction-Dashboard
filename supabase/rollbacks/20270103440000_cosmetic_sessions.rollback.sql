-- Rollback of 20270103440000_cosmetic_sessions: removes exactly its rows (ids from its audit row): the three services, their list items and reception copies, the
-- package and its reception templates. Refused once any was ordered, booked or sold.
begin;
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
commit;
