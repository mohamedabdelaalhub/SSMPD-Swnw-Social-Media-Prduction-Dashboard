-- Rollback of 20261130100000: for each list, the lines it linked go back to open (service_id '', confirmed false, review fields
-- removed), its items are deleted, the batch returns to draft, and its audit rows are removed. Stops if a list is no longer a draft.
begin;
do $$ declare a record; nrows jsonb; idx int; begin
  for a in select * from clinic_prices.audit where action = 'syndicate_code_links' and details->>'migration' = '20261130100000' order by id desc loop
    if not exists (select 1 from clinic_prices.lists where id = a.list_id and status = 'draft') then raise exception 'list % is no longer a draft — rollback stopped', a.list_id; end if;
    select b.rows into nrows from clinic_prices.batches b where b.id = (a.details->>'batch_id')::uuid for update;
    for idx in select jsonb_array_elements_text(a.details->'indexes')::int loop
      nrows := jsonb_set(nrows, array[idx::text], ((nrows->idx) - 'review_status' - 'reviewed_by' - 'reviewed_at' - 'review_note') || jsonb_build_object('service_id', '', 'confirmed', false));
    end loop;
    if jsonb_array_length(a.details->'indexes') > 0 then
      update clinic_prices.batches set rows = nrows, revision = revision + 1, status = 'draft' where id = (a.details->>'batch_id')::uuid;
      update clinic_prices.lists set revision = revision + 1 where id = a.list_id;
    end if;
    delete from clinic_prices.items where list_id = a.list_id and source_ref->>'migration' = '20261130100000';
    delete from clinic_prices.audit where id = a.id;
  end loop;
end $$;
commit;
