-- CBC missing at reception (reported 2026-12-01, relayed by main 7). Sono had no CBC service at all: proposal f68e6cb1
-- «CBC (Complete Blood Picture)» (from the lab linking, «not at pricelist») was still pending, so nothing could sync to reception.
-- The 61 in the price files is the doctors' syndicate 2026 total (code 5301), NOT a Sono price.
--   1. Approves proposal f68e6cb1 the way the price-lists screen does: creates the pricing service «CBC (Complete Blood Picture)»
--      (category from the proposal), base price = the Sono cash price below, booking enabled with the same booking department /
--      minutes as the other services of that category, booking code = the next free 7-digit code.
--   2. Links the CBC lines of the draft syndicate lists to it: code 5301 «تحاليل» in the four «لائحة نقابة الأطباء <year>» batches
--      (39 / 43 / 51 / 61) and the CBC line of «قائمة أسعار نقابة الاطباء 2023» (batch d5abbc40): each becomes an item at the list's own
--      price and its batch row is confirmed (review_note «ربط CBC — migration 20261201010000»). Lists stay draft.
--   3. Reception: nothing is written there. clinic_reception_snapshot / _command sync the catalogue (clinic_reception.sync_catalog),
--      so the live workspace gets CBC on its next load, at the Sono price (the center list «قائمة أسعار سونو / دار النقاهة» has
--      fallback 'base': a service it does not list is priced at its base price).
-- Audit: clinic_prices.audit (action 'cbc_service', details.migration '20261201010000'). Idempotent. Stops if a CBC service exists.
-- Rollback: supabase/rollbacks/20261201010000_cbc_service.rollback.sql
begin;
do $$
declare
  sono_price constant numeric := 0;   -- ← سعر سونو الكاش للـCBC (المالك). 0 = not decided yet: the migration refuses to run.
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  p clinic_prices.service_proposals%rowtype; sid uuid; dept text; mins int; code text; b record; x jsonb; idx int; sec uuid; nrows jsonb;
  done jsonb := '[]'; n int;
begin
  if actor is null then raise exception 'no actor for the audit'; end if;
  if exists (select 1 from clinic_prices.audit where action = 'cbc_service' and details->>'migration' = '20261201010000') then
    raise notice 'CBC already added by this migration — nothing to do'; return;
  end if;
  if sono_price is null or sono_price <= 0 then raise exception 'set sono_price (the Sono cash price of CBC) first'; end if;
  if exists (select 1 from public.pricing_services where active and name ~* '(^|[^a-z])cbc([^a-z]|$)|complete blood (picture|count)') then
    raise exception 'an active CBC service already exists — stop and link that one instead';
  end if;
  select * into p from clinic_prices.service_proposals where id::text like 'f68e6cb1%' for update;
  if p.id is null or p.status <> 'pending' then raise exception 'proposal f68e6cb1 is missing or no longer pending'; end if;

  -- 1. the pricing service, booking set up like its category
  select s.booking_department, s.booking_minutes into dept, mins from public.pricing_services s
   where s.active and s.booking_enabled and s.category = p.category and s.booking_department is not null and s.booking_minutes is not null
   group by 1, 2 order by count(*) desc limit 1;
  if dept is null then raise exception 'no booking-enabled service in category «%» to copy the booking department from', p.category; end if;
  select lpad((max(booking_code::bigint) + 1)::text, 7, '0') into code from public.pricing_services where booking_code ~ '^[0-9]{7}$';
  insert into public.pricing_services(name, category, base_price, supplies_used, profit_margin_percent, active, booking_enabled, canonical_unit, created_by,
                                      booking_code, booking_department, booking_minutes, booking_requires_device)
  values (p.name, p.category, sono_price, '[]', 0, true, true, p.unit, p.created_by, code, dept, mins, false)
  returning id into sid;
  update clinic_prices.service_proposals set status = 'approved', reviewed_by = actor, service_id = sid,
         review_note = 'اعتماد CBC — سعر سونو ' || sono_price || ' (المالك، migration 20261201010000)' where id = p.id;

  -- 2. link the CBC lines of the draft syndicate lists
  for b in select bt.id, bt.list_id, bt.rows, l.name from clinic_prices.batches bt join clinic_prices.lists l on l.id = bt.list_id
            where bt.status = 'draft' and l.status = 'draft' and l.deleted_at is null and translate(l.name, 'أإآة', 'اااه') like '%نقابه الاطباء%'
            order by l.name for update of bt loop
    nrows := b.rows;
    for idx in 0 .. jsonb_array_length(nrows) - 1 loop
      x := nrows->idx;
      if coalesce((x->>'confirmed')::boolean, false) then continue; end if;
      if not ((coalesce(x->>'code', '') = '5301' and coalesce(x->>'category', '') = 'تحاليل')
              or (coalesce(x->>'code', '') = '' and (x->>'name') ~* '^\W*complete blood picture\W*(\(?cbc\)?)?\W*$')) then continue; end if;
      if nullif(x->>'price', '')::numeric is null or (x->>'price')::numeric <= 0 then continue; end if;
      sec := null;
      if nullif(btrim(x->>'category'), '') is not null then
        insert into clinic_prices.sections(list_id, name) values (b.list_id, btrim(x->>'category')) on conflict (list_id, name) do nothing;
        select id into sec from clinic_prices.sections where list_id = b.list_id and name = btrim(x->>'category');
      end if;
      insert into clinic_prices.items(list_id, service_id, fixed_price, section_id, external_code, external_name, unit, source_ref, notes)
      values (b.list_id, sid, (x->>'price')::numeric, sec, coalesce(x->>'code', ''), x->>'name', coalesce(x->>'unit', ''),
              jsonb_build_object('migration', '20261201010000', 'batch_id', b.id, 'row', idx), 'ربط CBC — migration 20261201010000')
      on conflict (list_id, service_id) do nothing;
      if not found then continue; end if;
      nrows := jsonb_set(nrows, array[idx::text], x || jsonb_build_object('service_id', sid, 'confirmed', true, 'review_status', 'approved',
        'reviewed_by', actor, 'reviewed_at', now(), 'review_note', 'ربط CBC — migration 20261201010000'));
      done := done || jsonb_build_object('batch_id', b.id, 'list_id', b.list_id, 'list', b.name, 'row', idx, 'price', (x->>'price')::numeric);
    end loop;
    if nrows is distinct from b.rows then
      update clinic_prices.batches set rows = nrows, revision = revision + 1,
        status = case when not exists (select 1 from jsonb_array_elements(nrows) z where not coalesce((z->>'confirmed')::boolean, false)) then 'applied' else 'draft' end
       where id = b.id;
      update clinic_prices.lists set revision = revision + 1 where id = b.list_id;
    end if;
  end loop;

  insert into clinic_prices.audit(actor_id, action, list_id, details)
  select actor, 'cbc_service', (select id from clinic_prices.lists where list_kind = 'center' and contract_id is null and status = 'active' and deleted_at is null order by valid_from desc limit 1),
         jsonb_build_object('migration', '20261201010000', 'service_id', sid, 'proposal_id', p.id, 'code', code, 'department', dept, 'minutes', mins,
                            'sono_price', sono_price, 'linked', done);
  if not found then raise exception 'no active center list for the audit row'; end if;
  raise notice 'CBC: service % (code %, %, % min, Sono %), % syndicate line(s) linked: %', sid, code, dept, mins, sono_price, jsonb_array_length(done), done;
end $$;
commit;
