-- Live dry run of 20261130010000_contract_entities_setup. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261130010000_contract_entities_setup.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261130010000_contract_entities_setup.rollback.sql)" -f tests/contract-entities-setup-live-rollback.sql
-- Prints the three entities and their latest contract before / after, proves a second run changes nothing, that no other entity or
-- contract changed, and that the rollback restores the entities and contracts exactly.
begin;
create temp table ces_e0 as select id, name, category from public.contracting_entities;
create temp table ces_k0 as select id, entity_id, status, start_date, end_date, booking_billing_kind, cashback_percent, terms_notes from public.contracting_entity_contracts;
create or replace function pg_temp.ces_show(tag text) returns table(part text, entity text, category text, contract_status text, start_date date, end_date date, billing text, cashback numeric, note text)
language sql as $f$
  select tag, e.name, e.category, k.status, k.start_date, k.end_date, k.booking_billing_kind, k.cashback_percent, left(coalesce(k.terms_notes, ''), 60)
    from public.contracting_entities e
    left join lateral (select * from public.contracting_entity_contracts c where c.entity_id = e.id order by (c.status = 'active') desc, c.start_date desc limit 1) k on true
   where regexp_replace(translate(e.name, 'أإآةى', 'اااهي'), '\s+', '', 'g') in ('نقابهالاطباء', 'مشروععلاجنقابهالاطباء', 'ميدكارد', 'ميديكونسلت')
   order by e.name $f$;
select * from pg_temp.ces_show('before');
:body
select * from pg_temp.ces_show('after');
select 'other entities changed (must be 0)' part, count(*) from ces_e0 o join public.contracting_entities e on e.id = o.id
 where (e.name, e.category) is distinct from (o.name, o.category)
   and regexp_replace(translate(o.name, 'أإآةى', 'اااهي'), '\s+', '', 'g') not in ('نقابهالاطباء', 'مشروععلاجنقابهالاطباء');
select 'contracts changed' part, count(*) from ces_k0 o join public.contracting_entity_contracts c on c.id = o.id
 where (c.status, c.start_date, c.end_date, c.booking_billing_kind, c.cashback_percent) is distinct from (o.status, o.start_date, o.end_date, o.booking_billing_kind, o.cashback_percent);
select 'new contracts are negotiating' part, bool_and(c.status = 'negotiating') ok, count(*) from public.contracting_entity_contracts c where c.id not in (select id from ces_k0);
create temp table ces_a as select count(*) n from clinic_prices.rule_audit where details->>'migration' = '20261130010000';
:body
select 're-run is a no-op' part, (select count(*) from clinic_prices.rule_audit where details->>'migration' = '20261130010000') = (select n from ces_a) ok;
:rb
select 'rollback: entities restored' part, not exists ((select id, name, category from public.contracting_entities) except (select * from ces_e0))
  and not exists ((select * from ces_e0) except (select id, name, category from public.contracting_entities)) ok;
select 'rollback: contracts restored' part, not exists ((select id, entity_id, status, start_date, end_date, booking_billing_kind, cashback_percent, terms_notes from public.contracting_entity_contracts) except (select * from ces_k0))
  and not exists ((select * from ces_k0) except (select id, entity_id, status, start_date, end_date, booking_billing_kind, cashback_percent, terms_notes from public.contracting_entity_contracts)) ok;
rollback;
