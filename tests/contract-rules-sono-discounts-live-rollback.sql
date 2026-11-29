-- Live dry run of 20261130020000_contract_rules_sono_discounts (after 20261130010000). Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 \
--   -v mapping="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261129020000_service_group_mapping.sql)" \
--   -v setup="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261130010000_contract_entities_setup.sql)" \
--   -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261130020000_contract_rules_sono_discounts.sql)" \
--   -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261130020000_contract_rules_sono_discounts.rollback.sql)" \
--   -f tests/contract-rules-sono-discounts-live-rollback.sql
-- (mapping = #993 and setup = #1016 are no-ops when already applied; pass -v mapping= when #993 is applied.) Prints the frozen «سونو 2026» list (items vs Sono cash price today),
-- the rules per entity, one sample service per group with Sono 2026 price → contract price, proves no other contract's rules changed, a second run is a no-op, and the rollback restores exactly.
begin;
:mapping
:setup
create or replace function pg_temp.csd_cashp(p_service uuid, p_base numeric) returns text language plpgsql as $f$
begin return (clinic_prices.resolve(p_service, p_base, current_date, null))->>'price'; exception when others then return 'refused: ' || sqlerrm; end $f$;
create temp table csd_cash as select s.id, pg_temp.csd_cashp(s.id, s.base_price) p from public.pricing_services s where s.active;
create temp table csd_r0 as select * from clinic_prices.contract_price_rules;
create temp table csd_l0 as select id from clinic_prices.lists;
create temp table csd_i0 as select * from clinic_prices.items;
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
select 'sono 2026 list' part, l.name, l.list_kind, l.status, l.contract_id is null no_contract, count(i.id) items,
       count(*) filter (where i.fixed_price <> (clinic_prices.resolve_before_offer(i.service_id, s.base_price, least(current_date, date '2026-12-31'), null)->>'price')::numeric) differs_from_cash_today,
       (select count(*) from public.pricing_services where active) active_services
  from clinic_prices.lists l left join clinic_prices.items i on i.list_id = l.id left join public.pricing_services s on s.id = i.service_id
 where l.name = 'لائحة أسعار سونو 2026 — مرجع التعاقدات' and l.deleted_at is null group by l.id;
select 'rules point at the sono 2026 list' part, bool_and(r.source = 'list' and l.name = 'لائحة أسعار سونو 2026 — مرجع التعاقدات') ok, count(*)
  from csd_k k join clinic_prices.contract_price_rules r on r.contract_id = k.contract_id left join clinic_prices.lists l on l.id = r.source_list_id;
select 'cash price unchanged (sample)' part, bool_and(pg_temp.csd_cashp(s.id, s.base_price) is not distinct from c.p) ok, count(*)
  from public.pricing_services s join csd_cash c on c.id = s.id;
select 'rules per entity (must be 7)' part, k.entity, count(r.id) n, count(r.id) = 7 ok from csd_k k left join clinic_prices.contract_price_rules r on r.contract_id = k.contract_id group by 2 order by 2;
-- sample: first active service of each group; Sono price, expected contract price, and the live resolver's answer on an active contract
create temp table csd_s as select distinct on (clinic_prices.service_group(s.id)) clinic_prices.service_group(s.id) g, s.id, s.name, s.base_price
  from public.pricing_services s where s.active and exists (select 1 from clinic_prices.items i join clinic_prices.lists l on l.id = i.list_id where i.service_id = s.id and l.name = 'لائحة أسعار سونو 2026 — مرجع التعاقدات' and l.deleted_at is null) and clinic_prices.service_group(s.id) in ('consult','lab','radiology','clinics','emergency','dental','physio')
  order by clinic_prices.service_group(s.id), s.name;
select 'sample services (must be 7 groups)' part, count(*) n, count(*) = 7 ok,
       (select count(*) from public.pricing_services where active and clinic_prices.service_group(id) is null) active_without_group from csd_s;
create or replace function pg_temp.csd_try(p_service uuid, p_base numeric, p_contract uuid) returns text language plpgsql as $f$
begin return (clinic_prices.resolve(p_service, p_base, current_date, p_contract))->>'price'; exception when others then return 'refused: ' || sqlerrm; end $f$;
select 'sample price' part, k.entity, k.status, s.g, left(s.name, 40) service, (clinic_prices.resolve_before_offer(s.id, s.base_price, current_date, null)->>'price')::numeric sono,
       (select i.fixed_price from clinic_prices.items i where i.list_id = r.source_list_id and i.service_id = s.id) sono_2026,
       round((select i.fixed_price from clinic_prices.items i where i.list_id = r.source_list_id and i.service_id = s.id) * (1 + r.adjust_percent / 100)) expected,
       case when k.status = 'active' then pg_temp.csd_try(s.id, s.base_price, k.contract_id) else 'contract negotiating — no effect until activated' end resolver
  from csd_k k join clinic_prices.contract_price_rules r on r.contract_id = k.contract_id join csd_s s on s.g = r.group_code order by 2, 4;
-- «Sono 2027» simulation inside a savepoint (all undone): the three contracts are activated temporarily (negotiating ones too), prices
-- are read, then every Sono base price ×2 and the center list items ×2 — the contract prices must not move. count must be > 0.
savepoint csd_2027;
update public.contracting_entity_contracts set status = 'active' where id in (select contract_id from csd_k) and status <> 'active';
create temp table csd_before as select k.entity, k.contract_id, s.id, pg_temp.csd_try(s.id, s.base_price, k.contract_id) p from csd_k k cross join csd_s s;
select 'sono 2027 simulation: prices before (must be numbers)' part, entity, count(*) n, count(*) filter (where p ~ '^[0-9.]+$') priced from csd_before group by 2 order by 2;
update public.pricing_services set base_price = base_price * 2 where id in (select id from csd_s);
update clinic_prices.items i set fixed_price = i.fixed_price * 2 from clinic_prices.lists l
 where l.id = i.list_id and l.list_kind = 'center' and l.contract_id is null and l.status = 'active' and l.deleted_at is null and i.fixed_price is not null;
select 'sono 2027 simulation: cash price moved (must be t)' part, bool_or(pg_temp.csd_cashp(s.id, s.base_price) is distinct from c.p) ok
  from public.pricing_services s join csd_cash c on c.id = s.id where s.id in (select id from csd_s);
select 'sono 2027 simulation: contract price unchanged' part, count(*) > 0 and bool_and(b.p ~ '^[0-9.]+$' and pg_temp.csd_try(s.id, s.base_price, b.contract_id) = b.p) ok, count(*)
  from csd_before b join public.pricing_services s on s.id = b.id;
rollback to savepoint csd_2027;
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
select 'rollback: lists and items restored' part, not exists (select id from clinic_prices.lists except select id from csd_l0)
  and not exists (select * from clinic_prices.items except select * from csd_i0) and not exists (select * from csd_i0 except select * from clinic_prices.items) ok;
select 'rollback: audit rows removed' part, not exists (select 1 from clinic_prices.rule_audit where details->>'migration' = '20261130020000') ok;
rollback;
