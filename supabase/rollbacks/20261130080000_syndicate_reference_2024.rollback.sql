-- Rollback of 20261130080000_syndicate_reference_2024: removes what that migration added to «لائحة نقابة الأطباء 2024» — shares, the batch, items,
-- sections, editors, its audit row — and the list itself when the migration created it. Stops if the list is no longer a draft or
-- holds anything the migration did not add (someone linked or imported more since).
begin;
do $$ declare a record; lid uuid; begin
  select * into a from clinic_prices.audit where action = 'syndicate_import' and details->>'migration' = '20261130080000';
  if a.id is null then raise notice 'nothing to roll back'; return; end if;
  lid := a.list_id;
  if not exists (select 1 from clinic_prices.lists where id = lid and status = 'draft') then raise exception 'list is no longer a draft — rollback stopped'; end if;
  if exists (select 1 from clinic_prices.items where list_id = lid and coalesce(source_ref->>'migration', '') <> '20261130080000')
     or exists (select 1 from clinic_prices.batches where list_id = lid and filename <> 'syndicate-2024 (migration 20261130080000)')
     or exists (select 1 from clinic_prices.audit where list_id = lid and id <> a.id)
     or exists (select 1 from clinic_prices.aliases where list_id = lid)
     or exists (select 1 from public.contracting_entity_contracts where price_list_id = lid)
     or exists (select 1 from clinic_prices.contract_price_rules where source_list_id = lid) then
    raise exception 'the list was used or edited after the import — rollback stopped, nothing removed';
  end if;
  delete from clinic_prices.list_member_shares where list_id = lid and source_ref->>'migration' = '20261130080000';
  delete from clinic_prices.batches where list_id = lid;
  delete from clinic_prices.items where list_id = lid;
  delete from clinic_prices.audit where id = a.id;
  if (a.details->>'list_created')::boolean then
    delete from clinic_prices.list_editors where list_id = lid;
    delete from clinic_prices.sections where list_id = lid;
    delete from clinic_prices.lists where id = lid;
  else
    delete from clinic_prices.sections s where s.list_id = lid and not exists (select 1 from clinic_prices.items i where i.section_id = s.id);
  end if;
end $$;
commit;
