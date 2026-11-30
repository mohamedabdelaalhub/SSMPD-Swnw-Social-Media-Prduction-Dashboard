-- Rollback of 20261130110000_journalists_syndicate, newest first: each rule goes back to its old row (deleted when there was none);
-- the contract and the entity are deleted only if this migration created them and nothing else uses them; its audit rows are removed.
-- Stops (nothing restored) if a rule was edited afterwards, or the contract / entity is in use.
begin;
do $$
declare a record; o clinic_prices.contract_price_rules%rowtype; kid uuid; eid uuid;
begin
  for a in select * from clinic_prices.rule_audit where details->>'migration' = '20261130110000' and details->>'step' = 'rule' order by id desc loop
    if not exists (select 1 from clinic_prices.contract_price_rules c where c.id = (a.details->'new'->>'id')::uuid and c.source = a.details->'new'->>'source'
                   and c.source_list_id is not distinct from (a.details->'new'->>'source_list_id')::uuid and c.adjust_percent = (a.details->'new'->>'adjust_percent')::numeric
                   and c.rounding = (a.details->'new'->>'rounding')::numeric) then
      raise exception 'rule % changed after the migration — rollback stopped', a.details->>'group_code';
    end if;
    if a.details->'old' is null or jsonb_typeof(a.details->'old') = 'null' then
      delete from clinic_prices.contract_price_rules where id = (a.details->'new'->>'id')::uuid;
    else
      o := jsonb_populate_record(null::clinic_prices.contract_price_rules, a.details->'old');
      update clinic_prices.contract_price_rules set source = o.source, source_list_id = o.source_list_id, fixed_price = o.fixed_price, adjust_percent = o.adjust_percent,
        rounding = o.rounding, notes = o.notes, updated_by = o.updated_by, updated_at = o.updated_at where id = o.id;
    end if;
  end loop;
  select contract_id into kid from clinic_prices.rule_audit where details->>'migration' = '20261130110000' and details->>'step' = 'contract_created';
  if kid is not null then
    if exists (select 1 from clinic_prices.contract_price_rules where contract_id = kid)
       or not exists (select 1 from public.contracting_entity_contracts where id = kid and status = 'negotiating') then
      raise exception 'the contract is in use or no longer negotiating — rollback stopped';
    end if;
    delete from public.contracting_entity_contracts where id = kid;
  end if;
  select (details->>'entity_id')::uuid into eid from clinic_prices.rule_audit where details->>'migration' = '20261130110000' and details->>'step' = 'entity_created';
  if eid is not null then
    if exists (select 1 from public.contracting_entity_contracts where entity_id = eid) then raise exception 'the entity has other contracts — rollback stopped'; end if;
    delete from public.contracting_entities where id = eid;
  end if;
  delete from clinic_prices.rule_audit where details->>'migration' = '20261130110000';
end $$;
commit;
