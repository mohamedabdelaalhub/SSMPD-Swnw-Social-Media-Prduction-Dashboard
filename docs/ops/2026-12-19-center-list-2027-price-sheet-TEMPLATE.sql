-- OPS TEMPLATE (data op — fill the VALUES block, dry-run with ROLLBACK first, COMMIT only on the owner's word in the main chat).
-- Applies the owner's later 2027 price sheet to the DRAFT 2027 center list made by docs/ops/2026-12-19-center-list-2027.sql,
-- BEFORE it is sent for approval. No patient data.
-- PREFERRED PATH IS THE SCREEN (no file): open the 2027 draft → «رفع دفعة» → operation «تحديث الموجود وإضافة الجديد» → match/confirm
-- → «ضم» (price_import_command 'batch' + 'apply_batch'). Use this file only for a long CSV keyed by booking code.
--
-- Key: public.pricing_services.booking_code (the 7-digit code the staff sheets use); each code must match exactly ONE service, and
-- that service must already be an item of the draft (new services → add them from the screen). Price > 0, numbers only.
-- Writes (same columns the screen's price edits write): clinic_prices.items.fixed_price of the draft only; the draft's revision + 1
-- (open screens refresh); one clinic_prices.audit row (action 'ops_price_sheet_2027', actor = the owner) holding EVERY changed line
-- with its old and new price — that row is the saved copy the UNDO uses. Approved / pending / v4 lists are never touched (guard).
-- Guards: the draft exists exactly once (name «قائمة أسعار سونو / دار النقاهة», valid_from 2027-01-01, status 'draft', not deleted);
-- the sheet is not empty; no duplicate / unknown / ambiguous code; no service missing from the draft; no price ≤ 0. Any failure → nothing.

begin;
set local lock_timeout = '5s';

do $$
declare n int; a uuid; u uuid;
begin
  select count(*) into n from public.admins
   where active and role = 'super_admin' and regexp_replace(coalesce(name, ''), '\s+', '', 'g') = 'محمدعبدالعال';
  if n <> 1 then raise exception 'owner super_admin «محمد عبدالعال»: expected exactly 1 active account, found %', n; end if;
  select id, user_id into a, u from public.admins
   where active and role = 'super_admin' and regexp_replace(coalesce(name, ''), '\s+', '', 'g') = 'محمدعبدالعال';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  if public.my_admin_id() is distinct from a then raise exception 'acting as the owner failed'; end if;
end $$;

create temp table ps27_sheet(code text not null, new_price numeric not null) on commit drop;
insert into ps27_sheet(code, new_price)
select btrim(code), new_price from (values
  ('__EXAMPLE__', 0::numeric)   -- ← replace this line with the sheet rows, one per line: ('0001234', 450),
) v(code, new_price) where code <> '__EXAMPLE__';

create temp table ps27_rows on commit drop as
select s.code, s.new_price,
       (select count(*) from public.pricing_services p where p.booking_code = s.code) as matches,
       (select p.id from public.pricing_services p where p.booking_code = s.code limit 1) as service_id,
       (select p.name from public.pricing_services p where p.booking_code = s.code limit 1) as service,
       i.id as item_id, i.fixed_price as old_price
  from ps27_sheet s
  left join clinic_prices.lists l on l.name = 'قائمة أسعار سونو / دار النقاهة' and l.valid_from = '2027-01-01' and l.status = 'draft' and l.deleted_at is null
  left join clinic_prices.items i on i.list_id = l.id and i.service_id = (select p.id from public.pricing_services p where p.booking_code = s.code limit 1);

-- PREVIEW: every sheet line with its match and the change
select 'S1 preview' as part, code, service, matches, old_price, new_price, new_price - old_price as diff,
       case when matches <> 1 then 'STOP: code matches ' || matches || ' services' when item_id is null then 'STOP: not on the draft'
            when new_price <= 0 then 'STOP: price' when new_price = old_price then 'same' else 'change' end as decision
  from ps27_rows order by decision desc, code;

do $$
declare lid uuid; n int; ch jsonb;
begin
  select count(*) into n from clinic_prices.lists where name = 'قائمة أسعار سونو / دار النقاهة' and valid_from = '2027-01-01' and status = 'draft' and deleted_at is null;
  if n <> 1 then raise exception 'expected exactly 1 DRAFT 2027 center list, found %', n; end if;
  select id into lid from clinic_prices.lists where name = 'قائمة أسعار سونو / دار النقاهة' and valid_from = '2027-01-01' and status = 'draft' and deleted_at is null for update;
  if not exists (select 1 from ps27_sheet) then raise exception 'the sheet is empty — fill the VALUES block'; end if;
  if exists (select 1 from ps27_sheet group by code having count(*) > 1) then raise exception 'duplicate code in the sheet'; end if;
  if exists (select 1 from ps27_rows where matches <> 1 or item_id is null or new_price <= 0) then raise exception 'unknown / ambiguous code, service not on the draft, or price ≤ 0 — see S1'; end if;
  select jsonb_agg(jsonb_build_object('item_id', item_id, 'service_id', service_id, 'code', code, 'old', old_price, 'new', new_price) order by code)
    into ch from ps27_rows where new_price is distinct from old_price;
  if ch is null then raise notice 'nothing to change'; return; end if;
  update clinic_prices.items i set fixed_price = r.new_price from ps27_rows r where i.id = r.item_id and i.list_id = lid and r.new_price is distinct from r.old_price;
  update clinic_prices.lists set revision = revision + 1 where id = lid;
  insert into clinic_prices.audit(actor_id, action, list_id, details)
  values (public.my_admin_id(), 'ops_price_sheet_2027', lid, jsonb_build_object('ops_file', '2026-12-19-center-list-2027-price-sheet', 'changes', ch));
  raise notice 'changed % prices on draft %', jsonb_array_length(ch), lid;
end $$;

select 'S2 result' as part, count(*) filter (where i.fixed_price = r.new_price) as now_at_sheet_price, count(*) as sheet_lines
  from ps27_rows r join clinic_prices.items i on i.id = r.item_id;
commit;   -- dry-run: replace with rollback;

-- ===================== UNDO (owner's word; the list must still be a DRAFT) =====================
-- Restores the old price of every line of the LAST 'ops_price_sheet_2027' audit row whose current price is still that row's new price.
-- begin;
-- do $$ declare a clinic_prices.audit%rowtype; x jsonb; begin
--   select * into strict a from clinic_prices.audit where action = 'ops_price_sheet_2027' order by id desc limit 1;
--   if (select status from clinic_prices.lists where id = a.list_id) <> 'draft' then raise exception 'list is no longer a draft'; end if;
--   for x in select * from jsonb_array_elements(a.details->'changes') loop
--     update clinic_prices.items set fixed_price = (x->>'old')::numeric
--      where id = (x->>'item_id')::uuid and list_id = a.list_id and fixed_price = (x->>'new')::numeric;
--   end loop;
--   update clinic_prices.lists set revision = revision + 1 where id = a.list_id;
--   insert into clinic_prices.audit(actor_id, action, list_id, details) values (a.actor_id, 'ops_price_sheet_2027_undo', a.list_id, jsonb_build_object('undone_audit_id', a.id));
-- end $$;
-- commit;
