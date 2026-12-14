-- Rollback of 2026-12-14-er-iv-fluid-service. It removes the center-list item, the reception copies, the pricing service and the audit row.
-- It stops if the service was already booked or ordered. In that case keep it and switch it off from the price screen instead.
begin;
set local lock_timeout = '5s';
do $$ declare a clinic_prices.audit%rowtype; sid uuid; begin
  select * into a from clinic_prices.audit where action = 'add_service' and details->>'op' = '2026-12-14-er-iv-fluid-service';
  if a.id is null then raise notice 'nothing to roll back'; return; end if;
  sid := (a.details->>'service_id')::uuid;
  if exists (select 1 from clinic_reception.appointments ap join clinic_reception.services r on r.id = ap.service_id where r.pricing_service_id = sid)
     or exists (select 1 from clinic_reception.orders o join clinic_reception.services r on r.id = o.service_id where r.pricing_service_id = sid) then
    raise exception 'the service was already booked / ordered — rollback stopped (switch it off from the price screen instead)';
  end if;
  delete from clinic_prices.items where service_id = sid and source_ref->>'op' = '2026-12-14-er-iv-fluid-service';
  delete from clinic_reception.catalog_issues where source_id = sid;
  delete from clinic_reception.provider_service_scopes x where x.service_code = a.details->>'code'
    and not exists (select 1 from public.pricing_services p where p.booking_code = x.service_code and p.id <> sid);
  delete from clinic_reception.services where pricing_service_id = sid;
  delete from public.pricing_services where id = sid;
  delete from clinic_prices.audit where id = a.id;
end $$;
commit;
