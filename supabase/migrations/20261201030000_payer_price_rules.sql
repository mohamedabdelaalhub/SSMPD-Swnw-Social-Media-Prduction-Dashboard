-- Reception booking form + contract group price rules (gap found 2026-12-01 in the #1057 dry run, relayed by main 7).
-- clinic_reception.payer_price / clinic_reception_payer_options (20261123070000) priced a contract ONLY from a list linked to that
-- contract (clinic_prices.lists.contract_id), so a contract priced by group rules (clinic_prices.contract_price_rules — التجاريين,
-- ميد كارد, ميدي كونسلت, نقابة الصحفيين, …) never reached the booking form, even when active.
--   1. clinic_reception.payer_price: the previous body is kept as clinic_reception.payer_price_before_rules and called FIRST, so a
--      contract with its own active list is priced exactly as before. Only when that gives nothing (no contract list) and the contract
--      has rules, the price comes from clinic_prices.resolve_contract_rules (the same resolver as «جرّب سعر خدمة»). A rule that cannot
--      price the service (source list still a draft, service not in the list, service not mapped to a group) returns blocked = true
--      with the reason, so the form greys it out and the save refuses it (payer_contract_check refuses blocked).
--      list_id stays null for rule prices, so «اسم الجهة» lookups (entity_service_name) keep «نفس اسم سونو».
--   2. clinic_reception_payer_options: an active contract is listed when it has an active own list (as before) OR group rules.
-- No price of a contract with its own list changes; no rule, list or contract is written. Rollback restores both functions.
-- Rollback: supabase/rollbacks/20261201030000_payer_price_rules.rollback.sql
begin;
do $$ begin
  if to_regprocedure('clinic_reception.payer_price(uuid,uuid,date)') is null then raise exception 'apply 20261123070000 first'; end if;
  if to_regprocedure('clinic_prices.resolve_contract_rules(uuid,numeric,date,uuid)') is null then
    raise exception 'apply 20261127330000 (contract price rules) first'; end if;
  if to_regprocedure('clinic_reception.payer_price_before_rules(uuid,uuid,date)') is null then
    alter function clinic_reception.payer_price(uuid, uuid, date) rename to payer_price_before_rules;
  end if;
end $$;
revoke all on function clinic_reception.payer_price_before_rules(uuid, uuid, date) from public, anon, authenticated;

create or replace function clinic_reception.payer_price(p_contract uuid, p_service uuid, p_day date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare pr jsonb; base numeric; psid uuid; r jsonb;
begin
  pr := clinic_reception.payer_price_before_rules(p_contract, p_service, p_day);
  if pr is not null then return pr; end if;                     -- a contract with its own active list: unchanged
  if not exists (select 1 from clinic_prices.contract_price_rules where contract_id = p_contract) then return null; end if;
  select s.price, nullif(to_jsonb(s)->>'pricing_service_id', '')::uuid into base, psid from clinic_reception.services s where s.id = p_service;
  if base is null then return null; end if;
  if psid is null then
    return jsonb_build_object('price', null, 'blocked', true, 'source', 'contract_rule', 'list_id', null, 'list_name', 'قواعد تسعير العقد',
                              'reason', 'الخدمة مش مربوطة بالتسعير');
  end if;
  begin
    r := clinic_prices.resolve_contract_rules(psid, base, p_day, p_contract);
  exception when others then
    return jsonb_build_object('price', null, 'blocked', true, 'source', 'contract_rule', 'list_id', null, 'list_name', 'قواعد تسعير العقد', 'reason', sqlerrm);
  end;
  if r is null or nullif(r->>'price', '') is null then
    return jsonb_build_object('price', null, 'blocked', true, 'source', 'contract_rule', 'list_id', null, 'list_name', 'قواعد تسعير العقد',
                              'reason', 'الخدمة مش في عقد الجهة — الاستقبال هيأكد');
  end if;
  return jsonb_build_object('price', round(greatest((r->>'price')::numeric, 0), 2), 'blocked', false, 'source', 'contract_rule',
    'list_id', null, 'list_name', coalesce(nullif(r->>'reason', ''), 'قواعد تسعير العقد'), 'rule', r->>'rule', 'rule_source_list_id', r->>'source_list_id',
    'valid_from', null, 'valid_to', null);
end $$;
revoke all on function clinic_reception.payer_price(uuid, uuid, date) from public, anon, authenticated;

-- the form: active contracts with an own list (as before) OR group rules
create or replace function public.clinic_reception_payer_options(p_workspace uuid, p_service uuid default null, p_day date default null)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d date := coalesce(p_day, (now() at time zone 'Africa/Cairo')::date); contracts jsonb := '[]'::jsonb; unions jsonb := '[]'::jsonb;
begin
  perform clinic_reception.access(p_workspace, 'view');
  if to_regclass('public.contracting_entity_contracts') is not null and to_regclass('clinic_prices.lists') is not null then
    select coalesce(jsonb_agg(x order by x->>'entity_name'), '[]'::jsonb) into contracts from (
      select jsonb_build_object('contract_id', c.id, 'entity_name', e.name, 'category', e.category) ||
             coalesce(case when p_service is not null then clinic_reception.payer_price(c.id, p_service, d) end, '{}'::jsonb) x
        from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id
       where c.status = 'active' and e.category in ('insurance', 'unions', 'clubs')
         and (c.start_date is null or c.start_date <= d) and (c.end_date is null or c.end_date >= d)
         and (exists (select 1 from clinic_prices.lists l where l.contract_id = c.id and l.status = 'active' and d between l.valid_from and l.valid_to
                       and to_jsonb(l)->>'deleted_at' is null)
              or (to_regclass('clinic_prices.contract_price_rules') is not null
                  and exists (select 1 from clinic_prices.contract_price_rules r where r.contract_id = c.id)))) q;
  end if;
  if to_regclass('public.contracting_entities') is not null then
    select coalesce(jsonb_agg(jsonb_build_object('name', e.name, 'category', e.category) order by e.name), '[]'::jsonb) into unions
      from public.contracting_entities e where e.category in ('unions', 'clubs');
  end if;
  return jsonb_build_object('day', d, 'contracts', contracts, 'unions', unions);
end $$;
revoke all on function public.clinic_reception_payer_options(uuid, uuid, date) from public, anon;
grant execute on function public.clinic_reception_payer_options(uuid, uuid, date) to authenticated;
commit;
