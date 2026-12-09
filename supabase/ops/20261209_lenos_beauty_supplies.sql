-- Ops 2026-12-09 — «lenos» beauty consumables invoice (owner decisions: docs/owner-decisions/02-work-and-accounts/2026-12-09-beauty-supplies-lenos.md,
-- «انت اللي هتسجل يا باشا»). APPLY — run ONCE, after the dry-run (supabase/ops/20261209_lenos_beauty_supplies_dry_run.sql) came back all_ok.
-- Data only, no schema change. One transaction, same RPCs as the screens, as the owner's super-admin account:
--   1. supplier «lenos» 01010233660                                    public.inventory_save_catalog(central,'supplier',…)
--   2. 10 items, category «خامات التجميل», ml, 250 ml / pack, min 50 ml, patient_billable = false   public.inventory_save_catalog(central,'item',…)
--   3. «فاتورة مورد مباشرة» LENOS-20261206 dated 06/12/2026, 1 pack each = 3,855 into «رئيسي مستلزمات»
--                                                                      public.inventory_direct_invoice('save',…)  → Dr 1131 / Cr 2111
--      GEL CARBOXY 2 at 0 as on the invoice, note «سعره الطبيعي 500» (inventory_audit_events on the receipt and the item).
--   4. paid in cash outside the drawers from the November platform money held by Shorouk (before «عهدة المنصات» 07/12):
--      Dr 2111 مستحقات الموردين / Cr 2112 مستحقات منصات الحجز 3,855 (the center still owes the platforms; settled later), plus the
--      matching supplier detail (−3,855) so the supplier statement is 0. No drawer, shift, bank or expense account.
-- Guards: refuses if the supplier (phone or name), an invoice of this supplier with this reference / date + total, or any of the
-- 10 item names already exists — it can never be recorded twice. A rerun with the same token would also return the same receipt.
begin;
set local lock_timeout = '5s';

do $bsl$
declare
  -- WHO records it (live read 2026-12-09): the owner's own super-admin account «محمد عبدالعال» — the owner told Claude «انت اللي
  -- هتسجل يا باشا», and the «فاتورة مورد مباشرة» screen needs the manager of the central store (super admin qualifies). The same
  -- account files the platform offset, so nothing is attributed to an employee who did not do it.
  rec_admin constant uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92';
  central   constant uuid := '00000000-0000-4000-8000-000000000001';      -- «رئيسي مستلزمات» (kind central, is_main)
  inv_token constant uuid := '6b1e0c55-1e05-4d1b-9a77-120620261206';      -- fixed retry token: a re-run returns the same receipt
  inv_ref   constant text := 'LENOS-20261206';
  inv_date  constant date := '2026-12-06';
  inv_total constant numeric := 3855;
  cat       constant text := 'خامات التجميل';
  sup_name  constant text := 'lenos';
  sup_phone constant text := '01010233660';
  lines_def constant jsonb := '[
    {"name":"GEL CARBOXY 1","price":1200},
    {"name":"GEL CARBOXY 2","price":0,"note":"سعره الطبيعي 500 — جه على الفاتورة بصفر"},
    {"name":"اكني بيل","price":300},
    {"name":"الجا انزيم","price":550},
    {"name":"جيسنر لينوس","price":150},
    {"name":"سالسيلك 10","price":75},
    {"name":"غسول فوم","price":200},
    {"name":"محلول نضارة","price":150},
    {"name":"مون لايت","price":230},
    {"name":"ميزو هير البوستر","price":1000}]';
  uid uuid; sup uuid; item uuid; l jsonb; inv_lines jsonb := '[]'; r jsonb; rcpt uuid; e uuid; s numeric;
begin
  -- ------------------------------------------------------------------ guards (never record twice)
  if exists (select 1 from clinic_finance.supplier_receipts sr join public.inventory_suppliers s2 on s2.id = sr.supplier_id
              where (regexp_replace(s2.phone, '\D', '', 'g') like '%1010233660' or lower(trim(s2.name)) = sup_name)
                and (sr.reference = inv_ref or (sr.invoice_date = inv_date and sr.invoice_total = inv_total))) then
    raise exception 'فاتورة lenos بتاريخ 06/12/2026 (3,855) متسجلة قبل كده — مش هتتسجل تاني';
  end if;
  if exists (select 1 from clinic_finance.supplier_receipts sr where sr.invoice_date = inv_date and sr.invoice_total = inv_total
              and sr.supplier_id in (select id from public.inventory_suppliers where lower(name) like '%lenos%' or name like '%لينوس%')) then
    raise exception 'فيه فاتورة لنفس المورد بنفس التاريخ والإجمالي — مش هتتسجل تاني';
  end if;
  if exists (select 1 from public.inventory_suppliers where regexp_replace(phone, '\D', '', 'g') like '%1010233660'
              or lower(trim(name)) = sup_name or name like '%لينوس%') then
    raise exception 'المورد lenos (01010233660) موجود بالفعل — راجع قبل التسجيل';
  end if;
  if exists (select 1 from public.inventory_items i, jsonb_array_elements(lines_def) x
              where lower(regexp_replace(trim(i.name), '\s+', ' ', 'g')) = lower(x->>'name')) then
    raise exception 'صنف من أصناف الفاتورة موجود بالفعل — راجع قبل التسجيل';
  end if;
  if (select count(*) from clinic_finance.accounts where code in ('1131', '2111', '2112')) <> 3 then
    raise exception 'حسابات 1131 / 2111 / 2112 مش موجودة';
  end if;
  if (select sum((x->>'price')::numeric) from jsonb_array_elements(lines_def) x) <> inv_total then raise exception 'إجمالي البنود مش 3855'; end if;

  -- ------------------------------------------------------------------ act as the recorder (same RPCs as the screen)
  select user_id into uid from public.admins where id = rec_admin and active;
  if uid is null then raise exception 'حساب المسجّل مش نشط أو من غير تسجيل دخول'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
  if public.my_admin_id() is distinct from rec_admin then raise exception 'تعذر التسجيل باسم المسجّل'; end if;

  -- 1) supplier — «إضافة مورد» (inventory_save_catalog 'supplier', the workspace v2 path of inventory_save_supplier)
  sup := public.inventory_save_catalog(central, 'supplier', jsonb_build_object('p_id', null, 'p_name', sup_name, 'p_phone', sup_phone,
           'p_notes', 'مورد خامات التجميل (مستهلكات الجلسات). فاتورة 06/12/2026 اتدفعت كاش برّه الخزن من فلوس المنصات نوفمبر (مع شروق)',
           'p_active', true));

  -- 2) the 10 items — «إضافة صنف» (inventory_save_catalog 'item'): ml, 250 ml per pack, reorder at 50 ml, not billed to the patient
  for l in select value from jsonb_array_elements(lines_def) loop
    item := public.inventory_save_catalog(central, 'item', jsonb_build_object('p_id', null, 'p_sku', '', 'p_name', l->>'name',
              'p_category', cat, 'p_base_unit', 'ml', 'p_pack_unit', 'عبوة', 'p_units_per_pack', 250, 'p_minimum', 50,
              'p_markup', 0, 'p_sale_price', 0, 'p_use_standard_markup', false));
    if (select patient_billable from public.inventory_items where id = item) then
      raise exception 'الصنف «%» طالع بيتحاسب على المريض — المفروض لأ', l->>'name';
    end if;
    -- invoice line: 1 pack = 250 ml at the invoice price per pack (quantity in ml, cost per pack — same contract as the screen)
    inv_lines := inv_lines || jsonb_build_array(jsonb_build_object('item_id', item, 'quantity', 250, 'package_cost', (l->>'price')::numeric,
                   'lot_number', '', 'expiry_date', null));
  end loop;

  -- 3) «فاتورة مورد مباشرة» into «رئيسي مستلزمات»: stock +250 ml each, Dr 1131 / Cr 2111 per line (0-cost line posts nothing)
  r := public.inventory_direct_invoice('save', jsonb_build_object('supplier_id', sup, 'location_id', central, 'reference', inv_ref,
         'invoice_date', inv_date, 'document_url', '', 'token', inv_token, 'lines', inv_lines));
  rcpt := (r->>'id')::uuid;
  if (r->>'total')::numeric <> inv_total then raise exception 'إجمالي الفاتورة طلع % مش 3855', r->>'total'; end if;
  if clinic_finance.supplier_balance(sup) <> inv_total then raise exception 'رصيد المورد بعد الفاتورة مش 3855'; end if;

  -- the «0» line keeps its note on the invoice and on the item
  insert into public.inventory_audit_events(entity_id, kind, actor_id, detail)
    select x.id, 'invoice_line_note', rec_admin, 'فاتورة ' || inv_ref || ': GEL CARBOXY 2 بسعر 0 زي الفاتورة — سعره الطبيعي 500'
      from (select rcpt as id union all select id from public.inventory_items where name = 'GEL CARBOXY 2' and category = cat) x;

  -- 4) settlement — paid in cash OUTSIDE the drawers from the November platform money Shorouk held before «عهدة المنصات» (07/12).
  --    The center still owes the platforms this amount: Dr 2111 مستحقات الموردين / Cr 2112 مستحقات منصات الحجز = 3,855.
  --    No drawer, shift, bank or expense line. The supplier detail gets the matching −3,855 so its statement reads 0.
  --    (The manual journal refuses 2111 «الحساب التشغيلي يُصحح من قسمه» and supplier payment only credits 1111 / 1112, so this owner-
  --    ordered entry is posted with the ledger's own posting function, once, keyed to the receipt id — entries are unique per source.)
  e := clinic_finance.post('supplier_platform_offset', rcpt,
         'سداد فاتورة lenos ' || inv_ref || ' — اتدفعت كاش برّه الخزن من فلوس المنصات نوفمبر (مع شروق) — المركز لسه مديون للمنصات بالمبلغ',
         null, '2111', '2112', inv_total);
  insert into clinic_finance.supplier_events(supplier_id, amount, description)
    values (sup, -inv_total, 'سداد ' || inv_ref || ' من فلوس المنصات نوفمبر (مع شروق) — قيد ' || e || ' مدين 2111 / دائن 2112');
  insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (rec_admin, 'supplier_platform_offset', e, jsonb_build_object('receipt', rcpt, 'supplier', sup, 'amount', inv_total,
            'owner_decision', 'docs/owner-decisions/02-work-and-accounts/2026-12-09-beauty-supplies-lenos.md'));
  s := clinic_finance.supplier_balance(sup);
  if s <> 0 then raise exception 'رصيد المورد بعد السداد % مش صفر', s; end if;

  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  raise notice 'lenos: supplier %, receipt %, platform offset entry %', sup, rcpt, e;
end $bsl$;

commit;
