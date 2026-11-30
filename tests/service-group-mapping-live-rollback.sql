-- Live dry run of 20261129020000_service_group_mapping. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261129020000_service_group_mapping.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261129020000_service_group_mapping.rollback.sql)" -f tests/service-group-mapping-live-rollback.sql
-- Shows: (1) services per group after mapping and what stays unmapped; (2) the consultation overrides by service name, for the
-- owner's review; (3) resolve() prices: unchanged for every contract WITHOUT rules (must be 0), and listed for contracts WITH
-- rules (those are the intended effect); (4) re-run is a no-op; (5) the rollback leaves no mapping from this migration.
begin;
create temp table sgm_prices(sid uuid, kid uuid, has_rules boolean, p0 text);
do $$ declare s record; k record; v text; begin
  for k in select c.id, exists (select 1 from clinic_prices.contract_price_rules r where r.contract_id = c.id) hr
           from public.contracting_entity_contracts c where c.status = 'active' order by c.id limit 20 loop
    for s in select id, base_price from public.pricing_services where active order by id limit 80 loop
      begin v := clinic_prices.resolve(s.id, s.base_price, current_date, k.id)::text; exception when others then v := 'ERR ' || sqlerrm; end;
      insert into sgm_prices values (s.id, k.id, k.hr, v);
    end loop;
  end loop; end $$;
select 'before: mapped categories' part, count(*) from clinic_prices.service_group_categories;
:body
select 'after: services per group' part, g.name_ar, count(s.id) services
  from clinic_prices.service_groups g left join public.pricing_services s on s.active and clinic_prices.service_group(s.id) = g.code
  where g.scope = 'outpatient' group by g.name_ar, g.sort order by g.sort;
select 'still unmapped' part, coalesce(category, '(بدون قسم)') category, count(*) from public.pricing_services s
  where active and clinic_prices.service_group(s.id) is null group by 2 order by 3 desc;
select 'consultation override' part, details->>'category' category, details->>'name' service
  from clinic_prices.rule_audit where details->>'migration' = '20261129020000' and action = 'map_service' order by 2, 3;
do $$ declare s record; v text; same int := 0; changed int := 0; ruled int := 0; begin
  for s in select p.*, ps.base_price from sgm_prices p join public.pricing_services ps on ps.id = p.sid loop
    begin v := clinic_prices.resolve(s.sid, s.base_price, current_date, s.kid)::text; exception when others then v := 'ERR ' || sqlerrm; end;
    if v is distinct from s.p0 then if s.has_rules then ruled := ruled + 1; else changed := changed + 1; end if; else same := same + 1; end if;
  end loop;
  raise notice 'sampled %, unchanged %, changed_without_rules % (must be 0), changed_on_contracts_with_rules % (intended)', same + changed + ruled, same, changed, ruled;
  if changed > 0 then raise exception 'a contract without rules changed price'; end if; end $$;
create temp table sgm_after as select count(*) n from clinic_prices.service_group_categories;
:body
select 're-run is a no-op' part, (select count(*) from clinic_prices.service_group_categories) = (select n from sgm_after) ok;
:rb
select 'after rollback' part,
  (select count(*) from clinic_prices.service_group_categories c join clinic_prices.rule_audit a on a.details->>'migration' = '20261129020000' and a.action = 'map_category' and a.details->>'category' = c.category) categories_left,
  (select count(*) from clinic_prices.service_group_services o join clinic_prices.rule_audit a on a.details->>'migration' = '20261129020000' and a.action = 'map_service' and (a.details->>'service_id')::uuid = o.service_id) overrides_left;
rollback;
