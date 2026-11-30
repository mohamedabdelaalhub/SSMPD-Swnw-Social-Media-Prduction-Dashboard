-- After the four syndicate reference-list imports (20261130060000 … 090000): link every still-open line whose syndicate code + section
-- is linked to exactly ONE service in another of the four years (codes are stable across years; main 7 2026-11-30, «code propagation
-- بعد الأربعة»). This is what 2026 (imported first) could not use from 2023–2025. Same safety as the imports: one service only, the
-- item is created only if that service is not already in the list (else the line stays open), the batch row is marked confirmed with
-- review_note «ربط تلقائي — migration 20261130100000 (…)». Lists stay DRAFT; no price changes. Audit: clinic_prices.audit action
-- 'syndicate_code_links' (one row per list, with the row indexes). Idempotent. Rollback: supabase/rollbacks/20261130100000_….rollback.sql
begin;
do $$
declare
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  l record; b clinic_prices.batches%rowtype; x jsonb; idx int; sid uuid; sec uuid; done int[]; total int := 0; nrows jsonb;
begin
  if actor is null then raise exception 'no actor for the audit'; end if;
  if exists (select 1 from clinic_prices.audit where action = 'syndicate_code_links' and details->>'migration' = '20261130100000') then
    raise notice 'code links already made — nothing to do'; return;
  end if;
  drop table if exists pg_temp.syn_code;
  create temp table syn_code as
    select s.name section, it.external_code code, it.list_id, it.service_id
      from clinic_prices.audit a join clinic_prices.items it on it.list_id = a.list_id join clinic_prices.sections s on s.id = it.section_id
      join public.pricing_services ps on ps.id = it.service_id and ps.active
     where a.action = 'syndicate_import' and it.external_code <> '';
  for l in select a.list_id id, ls.name from clinic_prices.audit a join clinic_prices.lists ls on ls.id = a.list_id
            where a.action = 'syndicate_import' and ls.status = 'draft' order by ls.name loop
    select * into b from clinic_prices.batches where list_id = l.id and filename like 'syndicate-% (migration %)' for update;
    if b.id is null then continue; end if;
    nrows := b.rows; done := '{}';
    for idx in 0 .. jsonb_array_length(nrows) - 1 loop
      x := nrows->idx;
      if coalesce((x->>'confirmed')::boolean, false) or coalesce(x->>'code', '') = '' then continue; end if;
      select case when count(distinct c.service_id) = 1 then min(c.service_id::text)::uuid end into sid
        from syn_code c where c.list_id <> l.id and c.code = x->>'code' and c.section = x->>'category';
      if sid is null then continue; end if;
      select id into sec from clinic_prices.sections where list_id = l.id and name = x->>'category';
      insert into clinic_prices.items(list_id, service_id, fixed_price, section_id, external_code, external_name, unit, source_ref, notes)
      values (l.id, sid, (x->>'price')::numeric, sec, x->>'code', x->>'name', '',
              jsonb_build_object('migration', '20261130100000', 'sheet', x->>'sheet', 'row', (x->>'row')::int, 'price_column', 'السعر', 'linked_by', 'code_other_year'),
              'ربط تلقائي — migration 20261130100000')
      on conflict (list_id, service_id) do nothing;
      if not found then continue; end if;
      nrows := jsonb_set(nrows, array[idx::text], (x - 'suggested_service_id') || jsonb_build_object('service_id', sid, 'confirmed', true, 'review_status', 'approved',
        'reviewed_by', actor, 'reviewed_at', now(), 'note', '', 'review_note', 'ربط تلقائي — migration 20261130100000 (نفس كود النقابة والقسم في سنة تانية)'));
      done := done || idx;
    end loop;
    if cardinality(done) > 0 then
      update clinic_prices.batches set rows = nrows, revision = revision + 1,
        status = case when not exists (select 1 from jsonb_array_elements(nrows) z where not coalesce((z->>'confirmed')::boolean, false)) then 'applied' else 'draft' end
       where id = b.id;
      update clinic_prices.lists set revision = revision + 1 where id = l.id;
    end if;
    insert into clinic_prices.audit(actor_id, action, list_id, details) values (actor, 'syndicate_code_links', l.id,
      jsonb_build_object('migration', '20261130100000', 'batch_id', b.id, 'indexes', to_jsonb(done), 'linked', cardinality(done)));
    total := total + cardinality(done);
    raise notice '«%»: % more line(s) linked by code from another year', l.name, cardinality(done);
  end loop;
  drop table if exists pg_temp.syn_code;
  raise notice 'syndicate_reference_code_links: % line(s) linked', total;
end $$;
commit;
