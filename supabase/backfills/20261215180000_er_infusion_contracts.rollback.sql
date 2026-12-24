-- Rollback of 20261215180000_er_infusion_contracts: removes 0001432 from booking_service_ids of exactly the contracts in the backup
-- (only that id — any other change made to those contracts since stays), then drops the backup. The next sync_catalog drops its
-- clinic_reception.entity_contracts rows. Ends in ROLLBACK: the main chat changes the last line to COMMIT.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_prices.er_infusion_0001432_backup') is null then raise exception 'السكريبت 20261215180000 مش متطبّق'; end if;
end $$;
update public.contracting_entity_contracts c
   set booking_service_ids = array_remove(c.booking_service_ids, (select ps.id from public.pricing_services ps where to_jsonb(ps)->>'code' = '0001432'))
  from clinic_prices.er_infusion_0001432_backup b where b.contract_id = c.id;
select c.id contract_id, (select ps.id = any(c.booking_service_ids) from public.pricing_services ps where to_jsonb(ps)->>'code' = '0001432') still_has_new,
       cardinality(c.booking_service_ids) = cardinality(b.previous_booking_service_ids) same_size_as_before
  from clinic_prices.er_infusion_0001432_backup b join public.contracting_entity_contracts c on c.id = b.contract_id;
drop table clinic_prices.er_infusion_0001432_backup;
rollback;
