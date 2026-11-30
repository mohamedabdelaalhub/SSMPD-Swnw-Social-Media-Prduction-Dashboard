-- read-only probe (BEGIN … ROLLBACK, no writes) for the syndicate reference-list migrations
begin read only;
select 'lists' part, l.id, l.name, l.version, l.list_kind, l.status, l.contract_id is not null has_contract, l.issue_year, l.valid_from, l.valid_to,
       (select count(*) from clinic_prices.items i where i.list_id = l.id) items,
       (select count(*) from clinic_prices.items i where i.list_id = l.id and i.external_code <> '') items_with_code,
       (select count(*) from clinic_prices.aliases a where a.scope_key = 'list:' || l.id) aliases,
       (select count(*) from clinic_prices.batches b where b.list_id = l.id and b.status = 'draft') draft_batches,
       (select e.name from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id where k.id = l.contract_id) entity
  from clinic_prices.lists l where l.deleted_at is null and translate(l.name, 'أإآ', 'ااا') ~ 'نقاب' order by l.name, l.version;
select 'sample codes' part, l.name, i.external_code, left(i.external_name, 50) ext_name, left(s.name, 40) service
  from clinic_prices.items i join clinic_prices.lists l on l.id = i.list_id join public.pricing_services s on s.id = i.service_id
 where l.deleted_at is null and translate(l.name, 'أإآ', 'ااا') ~ 'نقاب' and i.external_code in ('5301', '3117', '4002', '6702', '5714') order by 2, 3;
select 'alias scopes' part, a.scope_key, count(*) n, count(*) filter (where a.external_code ~ '^[0-9]{4}$') four_digit_codes from clinic_prices.aliases a group by 2 order by 3 desc limit 15;
select 'service_proposals pending' part, count(*) from clinic_prices.service_proposals where status = 'pending';
select 'price list editors' part, a.id, a.role, a.full_name from public.admins a where a.active and a.has_price_lists_access order by 3;
rollback;
