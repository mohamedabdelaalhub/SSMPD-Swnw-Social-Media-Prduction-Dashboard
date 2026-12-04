-- Rollback of 20261201010000_cbc_service: unlinks the syndicate lines (rows back to open, items deleted), deactivates the reception
-- copies of the service, deletes the pricing service and returns proposal f68e6cb1 to pending, then removes its audit row.
-- Stops if the CBC service was already booked / ordered (it then stays; switch it off from the price screen instead).
begin;
do $$ declare a record; l jsonb; nrows jsonb; sid uuid; begin
  select * into a from clinic_prices.audit where action = 'cbc_service' and details->>'migration' = '20261201010000';
  if a.id is null then raise notice 'nothing to roll back'; return; end if;
  sid := (a.details->>'service_id')::uuid;
  if exists (select 1 from clinic_reception.appointments ap join clinic_reception.services r on r.id = ap.service_id where r.pricing_service_id = sid) then
    raise exception 'CBC was already booked — rollback stopped (switch the service off from the price screen instead)';
  end if;
  for l in select * from jsonb_array_elements(a.details->'linked') loop
    select rows into nrows from clinic_prices.batches where id = (l->>'batch_id')::uuid for update;
    nrows := jsonb_set(nrows, array[l->>'row'], ((nrows->((l->>'row')::int)) - 'review_status' - 'reviewed_by' - 'reviewed_at' - 'review_note')
                       || jsonb_build_object('service_id', '', 'confirmed', false));
    update clinic_prices.batches set rows = nrows, revision = revision + 1, status = 'draft' where id = (l->>'batch_id')::uuid;
    update clinic_prices.lists set revision = revision + 1 where id = (l->>'list_id')::uuid;
  end loop;
  delete from clinic_prices.items where service_id = sid and source_ref->>'migration' = '20261201010000';
  update clinic_prices.service_proposals set status = 'pending', reviewed_by = null, service_id = null, review_note = null where id = (a.details->>'proposal_id')::uuid;
  delete from clinic_reception.catalog_issues where source_id = sid;
  update clinic_reception.services set active = false where pricing_service_id = sid;
  delete from clinic_reception.services r where r.pricing_service_id = sid
    and not exists (select 1 from clinic_reception.appointments ap where ap.service_id = r.id);
  delete from public.pricing_services where id = sid;
  delete from clinic_prices.audit where id = a.id;
end $$;
commit;
