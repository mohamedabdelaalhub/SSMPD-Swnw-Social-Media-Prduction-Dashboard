-- READ-ONLY — «تركيب محلول غير شامل المستلزمات» (0001432, الطوارئ, 150) in the entity / insurer contracts (owner typed via main chat 9:
-- «ضيفها (للتأمين/العقود) انت وقولي محتاج ايه للاضافة»). Changes nothing (one transaction ending in ROLLBACK, selects only).
-- Where a contract «includes» a service — three places, all read here:
--   A) public.contracting_entity_contracts.booking_service_ids (pricing_services ids): what reception can book under the contract;
--      clinic_reception.sync_catalog prices EACH of them through clinic_prices.resolve(service, cash price, today, contract) into
--      clinic_reception.entity_contracts — if ONE service fails to price, the WHOLE contract is rejected at the next sync
--      (catalog_issues). So a service may only be added where it prices.
--   B) the contract's own price list (clinic_prices.lists.contract_id → clinic_prices.items: fixed price / discount per service; else
--      the list fallback 'base' (cash price) / 'discount' (list %) / none (= blocked)) — what clinic_reception.payer_price uses for a
--      payer «تعاقد» booking (payer_quote → order_quotes → claim);
--   C) contract price rules by group (clinic_prices.contract_price_rules; the service's group via clinic_prices.service_group): when a
--      contract has rules, resolve() prices from them (a fixed item on the contract's list wins), else refuses — never the cash price;
--   (+) public.insurance_plan_service_rules (per insurance plan of a contract): coverage / authorization rules per service.
-- Output: 1) the three services; 2) one row per contract that includes a sibling, with what 0001432 would price at there and why.
begin;
set local statement_timeout = '60s';
-- resolve() raises when a contract with rules does not price a service: catch it as text
create or replace function pg_temp.er_try_resolve_txt(p_service uuid, p_base numeric, p_contract uuid) returns text language plpgsql as $f$
declare r jsonb; begin
  r := clinic_prices.resolve(p_service, p_base, (now() at time zone 'Africa/Cairo')::date, p_contract);
  return coalesce(r->>'price', 'null') || coalesce(' · cov ' || (r->>'coverage'), '') || coalesce(' · ' || (r->>'source'), '');
exception when others then return 'ERR ' || left(sqlerrm, 120); end $f$;

-- 1) the services (pricing catalog + live reception copy)
select 'service' what, ps.id pricing_service_id, to_jsonb(ps)->>'code' code, ps.name, to_jsonb(ps)->>'base_price' base_price,
       to_jsonb(ps)->>'active' active, clinic_prices.service_group(ps.id) grp,
       (select string_agg(s.code || ' / ' || s.price || ' / ' || case when s.active then 'active' else 'off' end, ' · ')
          from clinic_reception.services s where s.pricing_service_id = ps.id) reception
  from public.pricing_services ps
 where to_jsonb(ps)->>'code' in ('0001432', '0000175') or ps.name like '%أنبوبة حنجرية%' or ps.name like '%تركيب محلول%'
 order by 3;

-- 2) every contract that includes a sibling (A, B or plan rules), and what 0001432 would get there
with nw as (select ps.id, coalesce(nullif(to_jsonb(ps)->>'base_price', '')::numeric, 150) base from public.pricing_services ps where to_jsonb(ps)->>'code' = '0001432' limit 1),
sib as (select ps.id, ps.name, to_jsonb(ps)->>'code' code from public.pricing_services ps
         where to_jsonb(ps)->>'code' = '0000175' or ps.name like '%أنبوبة حنجرية%'),
k as (
  select distinct c.id from public.contracting_entity_contracts c
   where exists (select 1 from sib where sib.id = any(c.booking_service_ids))
      or exists (select 1 from clinic_prices.lists l join clinic_prices.items i on i.list_id = l.id join sib on sib.id = i.service_id
                  where l.contract_id = c.id and to_jsonb(l)->>'deleted_at' is null)
      or (to_regclass('public.insurance_plan_service_rules') is not null and exists (
           select 1 from public.insurance_plans p join public.insurance_plan_service_rules r on r.plan_id = p.id join sib on sib.id = r.service_id
            where p.contract_id = c.id)))
select c.id contract_id, e.name entity, c.status, c.start_date, c.end_date, c.booking_billing_kind,
       (select string_agg(sib.name, ' + ') from sib where sib.id = any(c.booking_service_ids)) siblings_bookable,
       (select nw.id = any(c.booking_service_ids) from nw) new_already_bookable,
       (select count(*) from clinic_prices.contract_price_rules r where r.contract_id = c.id) rules,
       (select l.name || ' v' || l.version || ' (' || l.valid_from || '→' || l.valid_to || ', fallback ' || coalesce(l.fallback, '-') || ')'
          from clinic_prices.lists l where l.contract_id = c.id and l.status = 'active' and (now() at time zone 'Africa/Cairo')::date between l.valid_from and l.valid_to
           and to_jsonb(l)->>'deleted_at' is null order by l.version desc limit 1) active_list,
       (select string_agg(sib.name || ': ' || coalesce(i.fixed_price::text, coalesce(i.discount_percent, 0) || '%'), ' · ')
          from clinic_prices.lists l join clinic_prices.items i on i.list_id = l.id join sib on sib.id = i.service_id
         where l.contract_id = c.id and l.status = 'active' and to_jsonb(l)->>'deleted_at' is null) sibling_items,
       -- what resolve() (path A / C) gives 0001432 here — error text when it refuses
       (select pg_temp.er_try_resolve_txt(nw.id, nw.base, c.id) from nw) new_resolve,
       -- what payer_price (path B) gives the reception copy of 0001432 here
       (select clinic_reception.payer_price(c.id, s.id, (now() at time zone 'Africa/Cairo')::date)::text
          from nw join clinic_reception.services s on s.pricing_service_id = nw.id and s.active limit 1) new_payer_price,
       (select string_agg(sib.name || ': ' || pg_temp.er_try_resolve_txt(sib.id, coalesce(nullif(to_jsonb(ps)->>'base_price', '')::numeric, 0), c.id), ' · ')
          from sib join public.pricing_services ps on ps.id = sib.id) siblings_resolve
  from k join public.contracting_entity_contracts c on c.id = k.id join public.contracting_entities e on e.id = c.entity_id
 order by c.status, e.name;
rollback;
