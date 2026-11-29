-- Live dry run of 20261130020000_contract_rules_sono_discounts (after 20261130010000). Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 \
--   -v setup="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261130010000_contract_entities_setup.sql)" \
--   -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261130020000_contract_rules_sono_discounts.sql)" \
--   -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261130020000_contract_rules_sono_discounts.rollback.sql)" \
--   -f tests/contract-rules-sono-discounts-live-rollback.sql
-- (setup is a no-op when 20261130010000 is already applied.) Prints the rules per entity, one sample service per group with
-- Sono price → contract price, proves no other contract's rules changed, a second run is a no-op, and the rollback restores exactly.
begin;
:setup
create temp table csd_r0 as select * from clinic_prices.contract_price_rules;
create or replace function pg_temp.csd_key(t text) returns text language sql immutable as $f$ select regexp_replace(lower(translate(t, 'أإآةى', 'اااهي')), '\s+', '', 'g') $f$;
create temp table csd_k as
  select distinct on (e.id) e.name entity, k.id contract_id, k.status
    from public.contracting_entities e join public.contracting_entity_contracts k on k.entity_id = e.id
   where pg_temp.csd_key(e.name) in ('نقابهالتجاريين', 'ميدكارد', 'ميديكونسلت', 'selektiv') and k.status in ('active', 'negotiating')
   order by e.id, (k.status = 'active') desc, k.start_date desc;
select 'contracts found' part, entity, status from csd_k order by entity;
select 'before' part, k.entity, r.group_code, r.source, r.adjust_percent, r.rounding from csd_k k join clinic_prices.contract_price_rules r on r.contract_id = k.contract_id order by 2, 3;
:body
select 'after' part, k.entity, r.group_code, r.source, r.adjust_percent, r.rounding from csd_k k join clinic_prices.contract_price_rules r on r.contract_id = k.contract_id order by 2, 3;
select 'rules per entity (must be 7)' part, k.entity, count(r.id) n, count(r.id) = 7 ok from csd_k k left join clinic_prices.contract_price_rules r on r.contract_id = k.contract_id group by 2 order by 2;
-- sample: first active service of each group; Sono price, expected contract price, and the live resolver's answer on an active contract
create temp table csd_s as select distinct on (clinic_prices.service_group(s.id)) clinic_prices.service_group(s.id) g, s.id, s.name, s.base_price
  from public.pricing_services s where s.active and clinic_prices.service_group(s.id) in ('consult','lab','radiology','clinics','emergency','dental','physio')
  order by clinic_prices.service_group(s.id), s.name;
create or replace function pg_temp.csd_try(p_service uuid, p_base numeric, p_contract uuid) returns text language plpgsql as $f$
begin return (clinic_prices.resolve(p_service, p_base, current_date, p_contract))->>'price'; exception when others then return 'refused: ' || sqlerrm; end $f$;
select 'sample price' part, k.entity, k.status, s.g, left(s.name, 40) service, (clinic_prices.resolve_before_offer(s.id, s.base_price, current_date, null)->>'price')::numeric sono,
       round((clinic_prices.resolve_before_offer(s.id, s.base_price, current_date, null)->>'price')::numeric * (1 + r.adjust_percent / 100)) expected,
       case when k.status = 'active' then pg_temp.csd_try(s.id, s.base_price, k.contract_id) else 'contract negotiating — no effect until activated' end resolver
  from csd_k k join clinic_prices.contract_price_rules r on r.contract_id = k.contract_id join csd_s s on s.g = r.group_code order by 2, 4;
select 'other contracts'' rules changed (must be 0)' part, count(*) from (
  (select * from clinic_prices.contract_price_rules where contract_id not in (select contract_id from csd_k) except select * from csd_r0 where contract_id not in (select contract_id from csd_k))
  union all
  (select * from csd_r0 where contract_id not in (select contract_id from csd_k) except select * from clinic_prices.contract_price_rules where contract_id not in (select contract_id from csd_k))) d;
create temp table csd_a as select count(*) n from clinic_prices.rule_audit where details->>'migration' = '20261130020000';
:body
select 're-run is a no-op' part, (select count(*) from clinic_prices.rule_audit where details->>'migration' = '20261130020000') = (select n from csd_a) ok;
:rb
select 'rollback: rules restored exactly' part, not exists (select * from clinic_prices.contract_price_rules except select * from csd_r0)
  and not exists (select * from csd_r0 except select * from clinic_prices.contract_price_rules) ok;
select 'rollback: audit rows removed' part, not exists (select 1 from clinic_prices.rule_audit where details->>'migration' = '20261130020000') ok;
rollback;
