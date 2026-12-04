-- Live dry run of 20261130110000_journalists_syndicate. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261130110000_journalists_syndicate.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261130110000_journalists_syndicate.rollback.sql)" -f tests/journalists-syndicate-live-rollback.sql
begin;
create temp table js_e0 as select id, name, category from public.contracting_entities;
create temp table js_k0 as select id, entity_id, status, start_date, end_date, booking_billing_kind, cashback_percent from public.contracting_entity_contracts;
create temp table js_r0 as select * from clinic_prices.contract_price_rules;
select 'before: «نقابة الصحفيين» on live' part, count(*) from public.contracting_entities where regexp_replace(translate(name, 'أإآةى', 'اااهي'), '\s+', '', 'g') = 'نقابهالصحفيين';
:body
select 'after: entity + contract' part, e.name, e.category, k.status, k.start_date, k.booking_billing_kind billing, left(k.terms_notes, 70) note
  from public.contracting_entities e join public.contracting_entity_contracts k on k.entity_id = e.id
 where regexp_replace(translate(e.name, 'أإآةى', 'اااهي'), '\s+', '', 'g') = 'نقابهالصحفيين';
select 'after: rules (must be 7, all list = Sono 2026, −30, rounding 1)' part, count(*) n,
       bool_and(r.source = 'list' and l.name = 'لائحة أسعار سونو 2026 — مرجع التعاقدات' and r.adjust_percent = -30 and r.rounding = 1) ok
  from public.contracting_entities e join public.contracting_entity_contracts k on k.entity_id = e.id
  join clinic_prices.contract_price_rules r on r.contract_id = k.id join clinic_prices.lists l on l.id = r.source_list_id
 where regexp_replace(translate(e.name, 'أإآةى', 'اااهي'), '\s+', '', 'g') = 'نقابهالصحفيين';
-- sample: one service per group, Sono 2026 price → −30 %; and the resolver's answer with the contract activated inside a savepoint
create or replace function pg_temp.js_try(p_service uuid, p_base numeric, p_contract uuid) returns text language plpgsql as $f$
begin return (clinic_prices.resolve(p_service, p_base, current_date, p_contract))->>'price'; exception when others then return 'refused: ' || sqlerrm; end $f$;
savepoint js_act;
update public.contracting_entity_contracts k set status = 'active' from public.contracting_entities e
 where e.id = k.entity_id and regexp_replace(translate(e.name, 'أإآةى', 'اااهي'), '\s+', '', 'g') = 'نقابهالصحفيين';
select 'sample price (contract active only inside the savepoint)' part, r.group_code, left(s.name, 40) service, i.fixed_price sono_2026,
       round(i.fixed_price * 0.7) expected, pg_temp.js_try(s.id, s.base_price, k.id) resolver
  from public.contracting_entities e join public.contracting_entity_contracts k on k.entity_id = e.id
  join clinic_prices.contract_price_rules r on r.contract_id = k.id
  join lateral (select it.* from clinic_prices.items it where it.list_id = r.source_list_id and clinic_prices.service_group(it.service_id) = r.group_code order by it.service_id limit 1) i on true
  join public.pricing_services s on s.id = i.service_id
 where regexp_replace(translate(e.name, 'أإآةى', 'اااهي'), '\s+', '', 'g') = 'نقابهالصحفيين' order by 2;
rollback to savepoint js_act;
select 'other contracts'' rules changed (must be 0)' part, count(*) from (
  (select * from clinic_prices.contract_price_rules where contract_id in (select id from js_k0) except select * from js_r0)
  union all (select * from js_r0 except select * from clinic_prices.contract_price_rules where contract_id in (select id from js_k0))) d;
select 'other entities / contracts changed (must be 0)' part,
  (select count(*) from js_e0 o join public.contracting_entities e on e.id = o.id where (e.name, e.category) is distinct from (o.name, o.category))
  + (select count(*) from js_k0 o join public.contracting_entity_contracts c on c.id = o.id where (c.status, c.start_date, c.booking_billing_kind) is distinct from (o.status, o.start_date, o.booking_billing_kind)) n;
create temp table js_a as select count(*) n from clinic_prices.rule_audit where details->>'migration' = '20261130110000';
:body
select 're-run is a no-op (must be t)' part, (select count(*) from clinic_prices.rule_audit where details->>'migration' = '20261130110000') = (select n from js_a) ok;
:rb
select 'rollback: entities, contracts, rules restored (must be t)' part,
  not exists (select id, name, category from public.contracting_entities except select * from js_e0)
  and not exists (select id, entity_id, status, start_date, end_date, booking_billing_kind, cashback_percent from public.contracting_entity_contracts except select * from js_k0)
  and not exists (select * from clinic_prices.contract_price_rules except select * from js_r0) and not exists (select * from js_r0 except select * from clinic_prices.contract_price_rules)
  and not exists (select 1 from clinic_prices.rule_audit where details->>'migration' = '20261130110000') ok;
rollback;
