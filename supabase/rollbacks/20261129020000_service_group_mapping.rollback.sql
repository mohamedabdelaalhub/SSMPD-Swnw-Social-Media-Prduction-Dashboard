-- Rollback of 20261129020000_service_group_mapping: removes exactly the category mappings and service overrides that migration
-- wrote (found through its rule_audit rows), and audits the removal. Mappings made later from the screen are untouched.
begin;
insert into clinic_prices.rule_audit(actor_id, action, contract_id, details)
  select actor_id, 'rollback_' || action, null, details from clinic_prices.rule_audit
  where details->>'migration' = '20261129020000' and action in ('map_category', 'map_service');
delete from clinic_prices.service_group_services o using clinic_prices.rule_audit a
  where a.details->>'migration' = '20261129020000' and a.action = 'map_service' and o.service_id = (a.details->>'service_id')::uuid and o.group_code = a.details->>'group_code';
delete from clinic_prices.service_group_categories c using clinic_prices.rule_audit a
  where a.details->>'migration' = '20261129020000' and a.action = 'map_category' and c.category = a.details->>'category' and c.group_code = a.details->>'group_code';
commit;
