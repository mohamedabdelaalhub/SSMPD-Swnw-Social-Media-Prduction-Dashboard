-- «تركيب محلول غير شامل المستلزمات» (0001432, الطوارئ) → the entity / insurer contracts that already include its sibling ER services
-- («محلول وريدي» 0000175, «تركيب أنبوبة حنجرية (غير شامل المستلزمات)»). Owner typed (via main chat 9): «ضيفها (للتأمين/العقود)».
-- What it does: adds 0001432's pricing_services id to public.contracting_entity_contracts.booking_service_ids of every contract whose
-- list includes a sibling — ONLY where clinic_prices.resolve(0001432, its cash price, today, contract) gives a price without an error
-- (the contract's own rules / list / fallback — no price is invented here). A contract where it would NOT price is left untouched and
-- listed «needs the owner's price» (adding it there would make clinic_reception.sync_catalog reject that whole contract).
-- Nothing else changes: no price list item, no rule, no plan rule, no reception row (the next sync_catalog prices it into
-- clinic_reception.entity_contracts like the siblings).
-- Steps: run as is = PREVIEW + DRY RUN (ends in ROLLBACK). To APPLY, the main chat changes the last line to COMMIT after the owner's words.
-- Backup: clinic_prices.er_infusion_0001432_backup (contract, previous array, price it resolved to, who, when) — kept after COMMIT.
-- Rollback: supabase/backfills/20261215180000_er_infusion_contracts.rollback.sql (removes exactly this id from exactly these contracts).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';


do $$ begin
  if to_regclass('clinic_prices.er_infusion_0001432_backup') is not null then raise exception 'السكريبت ده اتطبّق قبل كده'; end if;
  if (select count(*) from public.pricing_services ps where to_jsonb(ps)->>'code' = '0001432') <> 1 then raise exception 'الخدمة 0001432 مش موجودة (أو موجودة أكتر من مرة) في التسعير'; end if;
end $$;

create or replace function pg_temp.er_try_resolve(p_service uuid, p_base numeric, p_contract uuid) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  r := clinic_prices.resolve(p_service, p_base, (now() at time zone 'Africa/Cairo')::date, p_contract);
  return coalesce(r, 'null'::jsonb);
exception when others then return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;

create table clinic_prices.er_infusion_0001432_backup (
  contract_id uuid primary key references public.contracting_entity_contracts(id),
  previous_booking_service_ids uuid[] not null,
  resolved jsonb not null,
  added_by text not null default current_user,
  added_at timestamptz not null default now());
alter table clinic_prices.er_infusion_0001432_backup enable row level security;
revoke all on clinic_prices.er_infusion_0001432_backup from public, anon, authenticated;

create temp table er_plan on commit drop as
with nw as (select ps.id, nullif(to_jsonb(ps)->>'base_price', '')::numeric base from public.pricing_services ps where to_jsonb(ps)->>'code' = '0001432'),
sib as (select ps.id from public.pricing_services ps where to_jsonb(ps)->>'code' = '0000175' or ps.name like '%أنبوبة حنجرية%')
select c.id contract_id, e.name entity, c.status, c.booking_service_ids, pg_temp.er_try_resolve(nw.id, nw.base, c.id) r, nw.id new_id, nw.base
  from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id cross join nw
 where exists (select 1 from sib where sib.id = any(c.booking_service_ids)) and not (nw.id = any(c.booking_service_ids));

-- PREVIEW: every candidate and the decision
select entity, status, contract_id,
       case when base is null or base <= 0 then 'skip: 0001432 has no cash price'
            when r ? 'error' then 'skip — needs the owner''s price: ' || (r->>'error')
            when nullif(r->>'price', '') is null then 'skip — needs the owner''s price: the contract list blocks it'
            else 'ADD at ' || (r->>'price') || coalesce(' (coverage ' || (r->>'coverage') || ')', '') end decision
  from er_plan order by 4, 1;

-- the write: only where it prices
insert into clinic_prices.er_infusion_0001432_backup(contract_id, previous_booking_service_ids, resolved)
select contract_id, booking_service_ids, r from er_plan where base > 0 and not (r ? 'error') and nullif(r->>'price', '') is not null;
update public.contracting_entity_contracts c set booking_service_ids = c.booking_service_ids || p.new_id
  from er_plan p join clinic_prices.er_infusion_0001432_backup b on b.contract_id = p.contract_id
 where c.id = p.contract_id;

-- AFTER: what changed (must equal the ADD rows above), and the price each now resolves to
select e.name entity, c.id contract_id, cardinality(b.previous_booking_service_ids) before_n, cardinality(c.booking_service_ids) after_n,
       b.resolved->>'price' price, (select p.new_id = any(c.booking_service_ids) from er_plan p where p.contract_id = c.id) has_new
  from clinic_prices.er_infusion_0001432_backup b join public.contracting_entity_contracts c on c.id = b.contract_id
  join public.contracting_entities e on e.id = c.entity_id order by 1;
rollback;
