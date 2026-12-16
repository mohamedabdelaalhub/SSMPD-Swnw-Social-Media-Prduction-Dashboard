-- Rollback of 20261216010000_medical_report_services: removes exactly the rows it added (ids from its clinic_prices.audit row) —
-- the two pricing services, their center-list items, the reception catalogue copies made by sync_catalog, and the unit providers
-- «التقارير الطبية» it created. Refused once any report service was ordered or a provider got bookings / orders / hours.
begin;
set local lock_timeout = '5s';
do $$
declare a clinic_prices.audit%rowtype; sids uuid[]; pids uuid[];
begin
  select * into a from clinic_prices.audit where action = 'medical_report_services' and details->>'migration' = '20261216010000';
  if a.id is null then raise exception 'الملف مش متطبق — مفيش حاجة ترجع'; end if;
  select array_agg((e->>'service_id')::uuid) into sids from jsonb_array_elements(a.details->'services') e;
  select coalesce(array_agg((e->>'provider_id')::uuid), '{}') into pids from jsonb_array_elements(a.details->'providers') e;
  if exists (select 1 from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id where s.pricing_service_id = any(sids))
     or exists (select 1 from clinic_reception.orders o where o.provider_id = any(pids))
     or exists (select 1 from clinic_reception.appointments ap where ap.provider_id = any(pids))
     or exists (select 1 from clinic_reception.weekly_slots ws where ws.provider_id = any(pids)) then
    raise exception 'خدمات التقرير الطبي اتطلبت أو مقدم الخدمة اتحجز عليه — الرجوع يدوي'; end if;
  delete from clinic_reception.catalog_issues where source_id = any(sids);
  delete from clinic_reception.services where pricing_service_id = any(sids);
  delete from clinic_reception.providers where id = any(pids);
  delete from clinic_prices.items where list_id = a.list_id and service_id = any(sids);
  delete from public.pricing_services where id = any(sids);
  delete from clinic_prices.audit where id = a.id;
end $$;
commit;
