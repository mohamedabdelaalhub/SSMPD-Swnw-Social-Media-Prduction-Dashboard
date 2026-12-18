-- 2026-12-18 — apply the owner's cleaned price list (81 items) — main 10's CSV md5 c352bbb510dd87c0e115a7dcba2a1949.
-- Run ONLY on the owner's typed word, via main. ONE transaction. Actor = the owner's own super_admin account («محمد عبدالعال», exactly
-- one active) through request.jwt.claims — public.inventory_is_manager() = has_role('super_admin') or has_role('general_manager')
-- (202610130003, never redefined), so the owner is accepted; no staff identity is used.
-- Per row: the SAME public.inventory_set_fixed_price(item, price) the «سعر بيع ثابت» screen uses (20261127280000): it writes
-- inventory_price_history + inventory_audit_events('fixed_price') and sets pricing_kind = 'fixed', fixed_sale_price = new.
-- KIND CHANGES: supply → fixed (stops following cost × markup); medicine → fixed (a medicine's price is ALWAYS its highest purchase
-- cost — inventory_set_pricing_kind uses markup 0 — so there is no call that keeps kind «medicine» with a typed public price);
-- an item already fixed just gets the new fixed price. A price below cost is allowed by the server; the PREVIEW lists those rows.
-- Saved first: clinic_finance.ops_price_list_20261218 (kind, fixed price, current price, markup, standard-markup flag, patient-billable).
-- Guards: owner unique + accepted · exactly 81 rows · all exist + active · new > 0 · 81 rows saved once (a re-run stops).
-- UNDO at the bottom: through the same functions (fixed → set_fixed_price(old); else set_pricing_kind(old kind, old markup)), the
-- standard-markup flag restored; a cost-plus price that moved because the cost changed meanwhile is listed, not forced.

begin;
-- the 81 cleaned prices (id, new sale price) — main 10's CSV md5 c352bbb510dd87c0e115a7dcba2a1949
create temp table pl_in(id uuid primary key, new_price numeric(14,2) not null) on commit drop;
insert into pl_in(id, new_price) values
  ('265a1460-e616-4f3a-a4cd-dcfa90e247cc', 150.00),
  ('119ef8d6-7e0b-4893-98ed-ee9960e322d9', 150.00),
  ('63e0aae9-a4fa-4b94-ad81-77812c532953', 75.00),
  ('48efa9aa-822c-419a-937e-45ce5cef78ce', 70.00),
  ('61d28feb-9f1e-4555-a7c0-9f18d2805e45', 60.00),
  ('fa8efbc1-423b-4a5d-9c3f-57fbf9a48153', 15.00),
  ('72f384d5-6566-424e-af96-f488552ecb1b', 15.00),
  ('2fe7b200-599e-4ead-a939-dddfedfb6b9e', 60.00),
  ('dda80959-4c87-48c0-8c80-82cc31ceae39', 60.00),
  ('51a48ec2-a3e9-4ef8-bcb4-cae008186bf6', 20.00),
  ('8c88ca36-1f3c-4f3b-800c-4eeb700b96bc', 15.00),
  ('6a8f13d9-5105-4e4f-90a8-00ef861479a2', 15.00),
  ('576fc1d6-bafa-4ca1-8d2d-2285554a8475', 20.00),
  ('6abc7ad0-5c81-438c-95f2-b688338cfc95', 40.00),
  ('20ead30a-6019-41d4-8475-94dd489c3615', 20.00),
  ('92a0d170-74ad-49f0-a96c-ed928548201b', 15.00),
  ('aa37d4b7-c625-4669-ad35-190461d347bd', 5.00),
  ('ae0ea722-1334-4397-ba1d-b8ae1d84e465', 20.00),
  ('6257ef35-1164-4a13-865f-31534f2d2b14', 5.00),
  ('3f4a2758-58ee-4a52-a6b8-11c77f484617', 5.00),
  ('3476f3ad-33d9-4576-a4e4-789a48b1f255', 5.00),
  ('b62c57f1-b5b0-41e4-8c8a-980b89844130', 5.00),
  ('5f76e43f-a2b6-4d2f-bbdb-998f60a771e6', 5.00),
  ('9917a89c-9683-41cb-be6a-beb9026ab755', 5.00),
  ('6db5cb85-764b-4c6b-aa4b-755ccfc18d74', 5.00),
  ('8f0a7b43-951e-44e1-80ae-1a92b3e33394', 5.00),
  ('7b5e912e-59df-4a96-805f-0c745f189d20', 5.00),
  ('99a8aeb9-e496-42c8-b8ef-d26b615cf643', 5.00),
  ('98fa2577-dd1c-4b26-a268-8b5b6992db0f', 10.00),
  ('37b34677-73ba-4781-9ffa-8e525bc83bef', 10.00),
  ('f5686e35-c234-4c53-9d66-587de2582a53', 5.00),
  ('017c0e2e-6882-4696-8379-a5be833583c7', 5.00),
  ('c970afa8-c17a-4f05-9d86-c76deac2f491', 100.00),
  ('c8df07cb-c07a-440e-bf31-93fbc2578517', 100.00),
  ('75c8b7a1-5b75-483c-ad6d-5f29bf349891', 20.00),
  ('da432723-4b8e-4a3e-b8bf-52d607c05192', 5.00),
  ('e4b12420-4a85-4c75-8dc5-4cfdd1355585', 80.00),
  ('ec983053-ca9a-4038-a2a5-32f504c1c880', 850.00),
  ('dac4b03c-b4e6-464f-9c6f-85a7e0b5d203', 5.00),
  ('f3d1ff0c-9581-49e3-983e-0e20cb115b0a', 5.00),
  ('29aba0d5-c3b6-437a-8026-1693bbe6f270', 5.00),
  ('2f0f73fb-9717-43b5-8151-7901ec23ac62', 150.00),
  ('271b0cb7-d693-4194-9ee5-7da7041d3870', 400.00),
  ('2771220e-b236-4e20-b91e-574a141f119e', 30.00),
  ('6b0e518a-ced9-467d-a50f-2a8f4182f53d', 40.00),
  ('43673163-7ac3-4eac-b1a1-ee06d188fe7f', 60.00),
  ('1a4740ff-9445-426c-bd5d-0df1c8e186ac', 80.00),
  ('f3c93b3e-6d62-4c24-8938-d6946d7a3cda', 60.00),
  ('ad53fb7d-542f-4295-a45b-8e4cff78e12a', 80.00),
  ('103d4628-85a4-4249-9fc2-04ca9a1caa12', 90.00),
  ('c6927917-c932-4edf-bf6a-f002f9c6b5ad', 30.00),
  ('94b19b10-f809-45fb-b8bc-0604c5f6b522', 40.00),
  ('72c38762-700c-4973-b2bc-4cd6017e9fdb', 150.00),
  ('8345c072-8906-4b4e-b70e-5ab1d8276139', 499.00),
  ('69c48c44-94c1-4d62-85fa-321b178493c5', 5.00),
  ('6f53af2a-0e80-438a-a04e-8cd534d8e7df', 5.00),
  ('8684011d-4636-4d5d-884a-cd82666d0119', 5.00),
  ('ae3d52d7-2210-4294-b2e0-6e7cfc9865c4', 20.00),
  ('26af8275-555c-453f-b9aa-6966c4e17b46', 5.00),
  ('75c98ca9-e8ab-4f0e-be23-f0976f69ce2e', 30.00),
  ('6d00525d-c896-428e-a712-0616cdafbaa1', 400.00),
  ('85f15d14-b8c2-4ccd-a23a-0d5cd54bfe07', 1.00),
  ('a9c201aa-44ee-402f-8b32-9d135d485e62', 700.00),
  ('f9ae98e9-88c4-4849-ab75-fdef58c66abd', 700.00),
  ('d2f5e878-7ce4-4cd3-bfdf-ed05ed96929d', 20.00),
  ('a71d20c1-f0e2-420f-8860-76c3fea0bd31', 20.00),
  ('9790ba8d-86fd-4db5-83f9-69d7444a2b8f', 10.00),
  ('4d2336bb-bede-4656-b55b-cf4c330f336b', 5.00),
  ('cfe754dd-863e-4813-94c4-06c0bae38cd1', 1.00),
  ('8be2f910-a751-47c6-ab80-4d387156927c', 500.00),
  ('21014d68-e386-40a9-9be2-1e953ddcf85e', 5.00),
  ('91a75f83-c76a-4156-ad6d-b4aaa06f0552', 400.00),
  ('c7ebdc9d-719e-461c-994f-b29d05b6b06f', 1000.00),
  ('09b082ed-cc3c-4474-a7d2-5116a9d974cd', 20.00),
  ('925aba57-8c21-42e1-acd2-dc42dc0c1168', 20.00),
  ('d2cdc7e4-a0e5-4f17-9c33-77ec8dc47508', 30.00),
  ('2542ce15-06dc-4c03-89e0-ced57e94feb2', 35.00),
  ('affb9351-b684-4f06-9a54-6c671438e91b', 35.00),
  ('e9a824f5-3cad-4d7d-b223-26c0bd5c017f', 5.00),
  ('92d07823-6830-4b36-b642-130dd5fe216a', 5.00),
  ('aef4e648-013c-40e5-ac89-7430ab3d001f', 5.00);

-- actor = the OWNER's own super_admin account (exactly one), never staff
do $$
declare n int; owner_uid uuid;
begin
  select count(*) into n from public.admins where active and role = 'super_admin' and name = 'محمد عبدالعال';
  if n <> 1 then raise exception 'expected exactly 1 active super_admin «محمد عبدالعال», found % — stop', n; end if;
  select user_id into owner_uid from public.admins where active and role = 'super_admin' and name = 'محمد عبدالعال';
  if owner_uid is null then raise exception 'the owner account has no login user — stop'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', owner_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', owner_uid::text, true);
  if not public.inventory_is_manager() then raise exception 'the owner account is not accepted by inventory_is_manager() — stop'; end if;
  select count(*) into n from pl_in; if n <> 81 then raise exception 'expected 81 rows, got % — stop', n; end if;
  select count(*) into n from pl_in p join public.inventory_items i on i.id = p.id and i.active;
  if n <> 81 then raise exception 'only % of 81 items exist and are active — stop', n; end if;
  if exists (select 1 from pl_in where not (new_price > 0) or new_price > 1000000) then raise exception 'a new price is ≤ 0 or too big — stop'; end if;
end $$;

-- PREVIEW: old → new per row, kind change, and rows below the highest purchase cost
select i.sku, i.name, i.pricing_kind as kind_now, i.current_sale_price as price_now, p.new_price,
       clinic_finance.inventory_highest_purchase(i.id) as highest_cost,
       p.new_price < coalesce(clinic_finance.inventory_highest_purchase(i.id), 0) as below_cost
  from pl_in p join public.inventory_items i on i.id = p.id order by below_cost desc, i.sku;

create table if not exists clinic_finance.ops_price_list_20261218 (
  item_id uuid primary key, row_before jsonb not null, new_price numeric(14,2) not null, saved_at timestamptz not null default now());
do $$
declare n int; r record;
begin
  insert into clinic_finance.ops_price_list_20261218(item_id, row_before, new_price)
    select i.id, jsonb_build_object('pricing_kind', i.pricing_kind, 'fixed_sale_price', i.fixed_sale_price, 'current_sale_price', i.current_sale_price,
             'markup_percent', i.markup_percent, 'use_standard_markup', i.use_standard_markup, 'patient_billable', i.patient_billable), p.new_price
      from pl_in p join public.inventory_items i on i.id = p.id
  on conflict (item_id) do nothing;
  get diagnostics n = row_count;
  if n <> 81 then raise exception 'saved % rows, expected 81 (already run?) — stop', n; end if;
  -- the SAME server function as the «سعر بيع ثابت» screen: price history + audit, kind → fixed
  for r in select id, new_price from pl_in order by id loop
    perform public.inventory_set_fixed_price(r.id, r.new_price);
  end loop;
end $$;

-- CHECK: 81 rows, every current_sale_price = new, kind fixed
select count(*) as items, count(*) filter (where i.current_sale_price = p.new_price) as price_ok,
       count(*) filter (where i.pricing_kind = 'fixed') as fixed,
       (select count(*) from public.inventory_price_history h join pl_in q on q.id = h.item_id where h.changed_at >= now() - interval '1 minute') as history_rows
  from pl_in p join public.inventory_items i on i.id = p.id;
commit;

-- ===================== UNDO (only on the owner's word; same functions, same owner identity) =====================
-- begin;
-- do $$ declare owner_uid uuid; r record; begin
--   select user_id into owner_uid from public.admins where active and role = 'super_admin' and name = 'محمد عبدالعال';
--   perform set_config('request.jwt.claims', jsonb_build_object('sub', owner_uid, 'role', 'authenticated')::text, true);
--   perform set_config('request.jwt.claim.sub', owner_uid::text, true);
--   for r in select item_id, row_before b from clinic_finance.ops_price_list_20261218 loop
--     if r.b->>'pricing_kind' = 'fixed' then perform public.inventory_set_fixed_price(r.item_id, (r.b->>'fixed_sale_price')::numeric);
--     else perform public.inventory_set_pricing_kind(r.item_id, r.b->>'pricing_kind', (r.b->>'markup_percent')::numeric); end if;
--     update public.inventory_items set use_standard_markup = (r.b->>'use_standard_markup')::boolean
--      where id = r.item_id and use_standard_markup is distinct from (r.b->>'use_standard_markup')::boolean;
--   end loop; end $$;
-- -- rows whose cost-plus price moved since (cost changed): listed, not forced
-- select i.sku, (s.row_before->>'current_sale_price')::numeric as before, i.current_sale_price as now from clinic_finance.ops_price_list_20261218 s
--   join public.inventory_items i on i.id = s.item_id where i.current_sale_price <> (s.row_before->>'current_sale_price')::numeric;
-- commit;
