-- Rollback of 20261130010000_contract_entities_setup, from its own rule_audit rows (newest first):
-- contracts it created are deleted (refused if a rule, price list link or claim already points at them), entities it created are
-- deleted, changed contract terms are restored, the syndicate name is restored. Audited as 'entity_setup_rollback'.
begin;
do $$
declare a record; actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
begin
  for a in select * from clinic_prices.rule_audit where action = 'entity_setup' and details->>'migration' = '20261130010000' order by id desc loop
    if a.details->>'step' = 'contract_created' then
      if exists (select 1 from clinic_prices.contract_price_rules where contract_id = a.contract_id)
         or exists (select 1 from public.contracting_entity_contracts where id = a.contract_id and (status = 'active' or price_list_id is not null)) then
        raise exception 'contract % is already in use (rules / active / price list) — roll back by hand', a.contract_id; end if;
      delete from public.contracting_entity_contracts where id = a.contract_id;
    elsif a.details->>'step' = 'entity_created' then
      delete from public.contracting_entities where id = (a.details->>'entity_id')::uuid;
    elsif a.details->>'step' = 'contract_terms' then
      update public.contracting_entity_contracts c set start_date = (a.details->'old'->>'start_date')::date, end_date = (a.details->'old'->>'end_date')::date,
        booking_billing_kind = a.details->'old'->>'booking_billing_kind',
        cashback_percent = coalesce((a.details->'old'->>'cashback_percent')::numeric, c.cashback_percent), updated_at = now() where c.id = a.contract_id;
    elsif a.details->>'step' = 'rename' then
      update public.contracting_entities set name = a.details->>'old_name', updated_at = now() where id = (a.details->>'entity_id')::uuid;
    end if;
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'entity_setup_rollback', a.contract_id, a.details);
  end loop;
  delete from clinic_prices.rule_audit where action = 'entity_setup' and details->>'migration' = '20261130010000';
end $$;
commit;
