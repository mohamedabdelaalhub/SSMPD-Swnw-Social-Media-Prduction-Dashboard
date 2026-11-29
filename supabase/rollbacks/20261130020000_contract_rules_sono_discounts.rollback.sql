-- Rollback of 20261130020000_contract_rules_sono_discounts: newest first, every rule it wrote goes back to its old row
-- (deleted when there was none), then its own audit rows are removed. Rules edited by hand afterwards are not touched: it stops.
begin;
do $$
declare a record; o clinic_prices.contract_price_rules%rowtype; n int := 0;
begin
  for a in select * from clinic_prices.rule_audit where action = 'rule_import' and details->>'migration' = '20261130020000' order by id desc loop
    if not exists (select 1 from clinic_prices.contract_price_rules c where c.id = (a.details->'new'->>'id')::uuid
                   and c.source = a.details->'new'->>'source' and c.adjust_percent = (a.details->'new'->>'adjust_percent')::numeric
                   and c.rounding = (a.details->'new'->>'rounding')::numeric) then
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
  delete from clinic_prices.rule_audit where action = 'rule_import' and details->>'migration' = '20261130020000';
  raise notice 'rollback 20261130020000: % rule(s) restored', n;
end $$;
commit;
