-- Rollback of 20261130020000_contract_rules_sono_discounts, newest first:
--   every rule it wrote goes back to its old row (deleted when there was none); then the frozen «لائحة أسعار سونو 2026 — مرجع التعاقدات»
--   it created is deleted with its items; then its own audit rows are removed.
-- It stops (nothing restored) if one of those rules was edited by hand afterwards, or if anything else now uses that list.
begin;
do $$
declare a record; o clinic_prices.contract_price_rules%rowtype; n int := 0; lid uuid;
begin
  for a in select * from clinic_prices.rule_audit where action = 'rule_import' and details->>'migration' = '20261130020000' and details->>'step' = 'rule' order by id desc loop
    if not exists (select 1 from clinic_prices.contract_price_rules c where c.id = (a.details->'new'->>'id')::uuid
                   and c.source = a.details->'new'->>'source' and c.source_list_id is not distinct from (a.details->'new'->>'source_list_id')::uuid
                   and c.adjust_percent = (a.details->'new'->>'adjust_percent')::numeric and c.rounding = (a.details->'new'->>'rounding')::numeric) then
      raise exception 'rule «%» / % changed after the import — rollback stopped, nothing restored', a.details->>'entity', a.details->>'group_code';
    end if;
    if a.details->'old' is null or jsonb_typeof(a.details->'old') = 'null' then
      delete from clinic_prices.contract_price_rules where id = (a.details->'new'->>'id')::uuid;
    else
      o := jsonb_populate_record(null::clinic_prices.contract_price_rules, a.details->'old');
      update clinic_prices.contract_price_rules set source = o.source, source_list_id = o.source_list_id, fixed_price = o.fixed_price,
        adjust_percent = o.adjust_percent, rounding = o.rounding, notes = o.notes, updated_by = o.updated_by, updated_at = o.updated_at
       where id = o.id;
    end if;
    n := n + 1;
  end loop;
  select (details->>'list_id')::uuid into lid from clinic_prices.rule_audit
   where action = 'rule_import' and details->>'migration' = '20261130020000' and details->>'step' = 'list_created';
  if lid is not null then
    if exists (select 1 from clinic_prices.contract_price_rules where source_list_id = lid)
       or exists (select 1 from public.contracting_entity_contracts where price_list_id = lid)
       or exists (select 1 from clinic_prices.lists where id = lid and contract_id is not null)
       or exists (select 1 from clinic_prices.audit where list_id = lid) then
      raise exception 'the Sono 2026 reference list is used by something else now — rollback stopped, nothing restored';
    end if;
    delete from clinic_prices.items where list_id = lid;
    delete from clinic_prices.lists where id = lid;
  end if;
  delete from clinic_prices.rule_audit where action = 'rule_import' and details->>'migration' = '20261130020000';
  raise notice 'rollback 20261130020000: % rule(s) restored, reference list %', n, case when lid is null then 'not created by it' else 'deleted' end;
end $$;
commit;
