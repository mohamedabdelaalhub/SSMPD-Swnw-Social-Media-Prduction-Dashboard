-- Rollback of 20261130050000: restores each renamed draft's old name and notes, then removes its audit rows.
-- Stops if a renamed list is no longer an empty draft (someone started using it).
begin;
do $$ declare a record; begin
  for a in select * from clinic_prices.audit where action = 'rename_empty_draft' and details->>'migration' = '20261130050000' order by id desc loop
    if exists (select 1 from clinic_prices.items where list_id = a.list_id) or exists (select 1 from clinic_prices.batches where list_id = a.list_id)
       or not exists (select 1 from clinic_prices.lists where id = a.list_id and status = 'draft' and name = a.details->>'new_name') then
      raise exception 'list % is no longer the renamed empty draft — rollback stopped', a.list_id;
    end if;
    update clinic_prices.lists set name = a.details->>'old_name', notes = a.details->>'old_notes' where id = a.list_id;
  end loop;
  delete from clinic_prices.audit where action = 'rename_empty_draft' and details->>'migration' = '20261130050000';
end $$;
commit;
