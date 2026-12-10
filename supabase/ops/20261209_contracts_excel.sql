-- OWNER ORDER (2026-12-09, main chat, verbatim): «حدث التعاقادات علي الملف» — the file is the owner's SWNW_Contracts.xlsx
-- (branch docs/contracts-excel @ 23bd9ff3, contracts/SWNW_Contracts.xlsx); his answers on its open points came through main chat 8
-- (volume discounts are YEARLY; AMIS = نقابة التجاريين; Press's «Sono − 30 % cash» is wrong; leave Engineers / Misr Life as they are).
-- Owner's answers 2026-12-10 (main chat 8): Press has TWO arrangements; physio by organs; SehaOne consult 200 over its list's 300;
-- «Volume Discount» = a YEARLY CASHBACK to the insurer (reference only, never a price discount); Mednet / MedRight start 2026-09-01.
-- Owner 2026-12-10 (second round): Press deferred «لازم ب جواب تحويل وكارنيه ساري سجله من اكتوبر ٢٠٢٦»; SehaOne psychiatry 200;
-- «موافق ضيف» = two physio catalog services (2 organs / 3+ organs) with per-contract prices, and an own list for لميتلس كير.
-- Ops 2026-12-09 — insurance / company contracts brought to the sheet. Data only; needs migration 20261210010000 (applied live).
-- Migration 20261210200000 (claim admin fee from the contract actually used) should be applied before Press's deferred contract is
-- activated (not required by this script).
--   نقابة الصحفيين   (a) cash contract 3bf596c1 «Sono 2026 − 30 %» kept AS IS; (b) NEW second contract on the same entity, contractual
--                   (member card + the syndicate's referral / «ابونيه»), deferred, from 2026-10-01, requires a referral letter + a
--                   valid member card (terms notes): syndicate 2026 + admin fee 5 % («negotiating»)
--   لميتلس كير      consult fixed 200 (other groups already syndicate 2023), admin 5 %, yearly cashback 50k–100k 2 % · >100k 3 %
--   ميدي كونسلت     admin 1 % (rules = Sono 2026 − 30 % already)
--   ميد شور         syndicate 2024, consult fixed 200, admin 5 %, yearly cashback 0–30k 3 · 30–50k 5 · 50–100k 7 · >100k 10 %;
--                   removes the 10-28 import's «3+ organs» line wrongly matched to «جلسة كشف وتقييم علاج طبيعي» (120)
--   صحة وان         syndicate 2023, consult fixed 200 + its list's three 300 consult items → 200, «كشف أسنان» 50, physio 1 organ 100
--                   (already), admin 3 %; NO lab rule (Cairo Curative 2021 list: they will send it)
--   مصر هيلث كير    syndicate 2025, dental → syndicate 2023, consult fixed 300 («كشف أسنان» 50 already), physio 1 organ 130 (new
--                   list item), admin 3 %, yearly cashback 200k–500k 1 · 500k–1M 2 · 1M–2M 3 · >2M 4 %
--   شركة ميد نت     syndicate 2024, consult fixed 170 («كشف أسنان» 30 already), physio 1 organ 60 → 100, removes the same wrong
--                   «3+ organs» item, admin 5 %, contract start 2026-10-28 → 2026-09-01
--   ميد رايت MedRight      NEW: syndicate 2024 − 10 %, consult 200, yearly cashback 0–10k 2 … >100k 8 %, start 2026-09-01 («negotiating»)
--   ميد مارك MedMark TPA   NEW: Sono 2026 reference − 30 % («negotiating», start = apply date, to confirm)
--   نقابة التجاريين → «نقابة التجاريين (AMIS)» (same entity, contract and rules)
--   Untouched: ميد كارد, selektiv, عناية, مشروع علاج نقابة الأطباء, نقابة المهندسين, مصر لتامينات الحياة, Press's cash contract, the rest.
-- Physio by organs: NEW services «جلسة علاج طبيعي — عضوين» / «— 3 أعضاء أو أكثر» (category / booking department / minutes of
-- «جلسة علاج طبيعي» SVC-0001166, Sono price 2× / 3× = 1,000 / 1,500, also in the Sono 2026 reference list); per-organ own-list
-- prices: لميتلس كير 110 / 150 / 180 (NEW own list, draft + link pending until «تفعيل العقد»), صحة وان 100 / 130 / 250,
-- مصر هيلث كير 130 / 180 / 200, شركة ميد نت 100 / 120 / 120.
-- The syndicate lists 2023–2026 are still DRAFT: their rules price nothing until activated. The yearly cashback is stored, not accrued.
-- Rules / admin fees: public.contract_price_rules_command (the contracts screen's RPC) as the owner's super-admin account
-- (request.jwt.claims). Entities, contracts, tiers, the list item and the rename: direct writes, each in clinic_prices.rule_audit
-- (action 'contracts_excel', details.ops '20261209_contracts_excel') / clinic_prices.audit (list items, with the row before).
-- Guards: refuses if details.ops '20261209_contracts_excel' is already in rule_audit (never twice), or if anything differs from the
-- state read on live 2026-12-09/10 (pinned ids, statuses, admin fees 0, no tiers, Press = one cash contract with Sono − 30 %, the
-- list items at their read prices, Mednet start 2026-10-28, MedRight/MedMark absent …).
-- APPLY — run ONCE, after supabase/ops/20261209_contracts_excel_dry_run.sql came back all_ok.
begin;
set local lock_timeout = '5s';

do $cx$
declare
  -- WHO: the owner's own super-admin account «محمد عبدالعال» (live read 2026-12-09) — he gave the order; the rules and admin fees go
  -- through the contracts screen's own RPC (public.contract_price_rules_command) under his identity, so its permission checks and
  -- clinic_prices.rule_audit rows are the screen's. Entity / contract / tier / list-item writes have no RPC: direct, each audited.
  rec_admin constant uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92';
  ops_key   constant text := '20261209_contracts_excel';
  note      constant text := 'شيت التعاقدات SWNW_Contracts.xlsx — المالك 2026-12-09 «حدث التعاقادات علي الملف»';
  -- reference lists (live 2026-12-09). The four syndicate lists are still DRAFT (Dr. Dina's linking): a rule on them prices nothing
  -- until the list is activated — the service reads «مالهاش سعر في لايحة المصدر — الاستقبال هيأكد», exactly what the own lists'
  -- fallback 'block' gives today for a service outside them.
  l23  constant uuid := 'b6bdacd9-8693-4ebb-8699-883bf359bedc';   -- لائحة نقابة الأطباء 2023
  l24  constant uuid := '708a29bf-9b91-458e-9d56-39a742fdb107';   -- لائحة نقابة الأطباء 2024
  l25  constant uuid := '5f9167a0-bec6-4097-9658-8dbb7050889a';   -- لائحة نقابة الأطباء 2025
  l26  constant uuid := '3426ff70-97ba-425e-908d-e8fff6353c7e';   -- لائحة نقابة الأطباء 2026
  sono constant uuid := '0bb1bf6a-458b-480b-9b1d-8e6ef30dc8e6';   -- لائحة أسعار سونو 2026 — مرجع التعاقدات (active)
  dental_consult constant uuid := '7c5afa3c-dcc6-4203-a771-6772a66a8d12';  -- «كشف الأسنان» SVC-0001373 (group consult)
  physio_session constant uuid := 'aae9fa3f-a51d-44d9-83e9-b8538b05b7bc';  -- «جلسة علاج طبيعي» SVC-0001166 (= one organ)
  physio_assess  constant uuid := 'b49857a5-4457-4fa3-875d-768a2d37aafb';  -- «جلسة كشف وتقييم علاج طبيعي» SVC-0001169
  sehha_list constant uuid := '0f6bee47-14e3-4a5a-b53e-e2843ad203e5';      -- قائمة أسعار صحة وان (own list, active, linked)
  amis_entity constant uuid := '1f597410-ce50-445b-8539-70ef565362b5';
  grps constant text[] := array['consult', 'lab', 'radiology', 'clinics', 'emergency', 'dental', 'physio'];
  -- contract → entity, expected status, admin fee, rules {group: {list, adj} | {fixed}}; a group left out of "rules" is not touched
  plan jsonb; item_edits jsonb; item_before jsonb; physio_items jsonb; svc2 uuid; svc3 uuid; session_price numeric; base_svc record; code2 text; code3 text; lim_list uuid;
  uid uuid; c jsonb; g text; spec jsonb; kid uuid; eid uuid; n int; sec uuid; x record; t jsonb; i int;
begin
  plan := jsonb_build_array(
    -- نقابة الصحفيين has TWO arrangements (owner 2026-12-10): (a) cash = the live contract 3bf596c1 «Sono 2026 − 30 %» — NOT touched;
    -- (b) contractual (member card + the syndicate's referral / «ابونيه»), deferred: a SECOND contract row on the same entity.
    jsonb_build_object('key', 'press_deferred', 'name', 'نقابة الصحفيين', 'entity', 'bbe11a38-cf2f-4408-9358-434ba5a6a6bc', 'new_contract', true,
      'start', '2026-10-01', 'status', 'negotiating', 'admin_fee', 5,
      'terms', 'تعاقدي (آجل) من 2026-10-01 — لازم جواب تحويل من النقابة + كارنيه عضوية ساري (المالك 2026-12-10 «نقابة الصحفيين الاجل لازم ب جواب تحويل وكارنيه ساري سجله من اكتوبر ٢٠٢٦»): في «طريقة الدفع» جواب التحويل = صورة الموافقة ورقمه = رقم الموافقة، ورقم الكارنيه في خانة الكوبون / الكارنيه، والاستقبال يتأكد إن الكارنيه ساري. لايحة نقابة الأطباء 2026 + مصاريف إدارية 5%. التعامل النقدي (لايحة سونو 2026 − 30%) عقد تاني منفصل للجهة نفسها. ',
      'rules', jsonb_build_object('consult', jsonb_build_object('list', l26, 'adj', 0), 'lab', jsonb_build_object('list', l26, 'adj', 0),
        'radiology', jsonb_build_object('list', l26, 'adj', 0), 'clinics', jsonb_build_object('list', l26, 'adj', 0),
        'emergency', jsonb_build_object('list', l26, 'adj', 0), 'dental', jsonb_build_object('list', l26, 'adj', 0), 'physio', jsonb_build_object('list', l26, 'adj', 0))),
    jsonb_build_object('key', 'limitless', 'name', 'لميتلس كير', 'contract', 'ee573998-675d-42d8-b0c8-710a1c762423', 'entity', '0af40dd7-d069-446e-943f-b95baf0122be',
      'status', 'negotiating', 'admin_fee', 5,
      'rules', jsonb_build_object('consult', jsonb_build_object('fixed', 200)),
      'tiers', '[[50000,100000,2],[100000,null,3]]'::jsonb),
    jsonb_build_object('key', 'mediconsult', 'name', 'ميدي كونسلت', 'contract', '3e87729e-f0c2-4fc0-aaa3-7a8b33850170', 'entity', 'ad0c17c9-edb5-4147-9229-5948a7595ec0',
      'status', 'negotiating', 'admin_fee', 1, 'rules', '{}'::jsonb),
    jsonb_build_object('key', 'medsure', 'name', 'ميد شور', 'contract', '2916c549-915f-426b-a868-ec0b50f4ddcc', 'entity', '73683395-3027-48c6-a594-daf35fb261e8',
      'status', 'active', 'admin_fee', 5,
      'rules', jsonb_build_object('consult', jsonb_build_object('fixed', 200), 'lab', jsonb_build_object('list', l24, 'adj', 0),
        'radiology', jsonb_build_object('list', l24, 'adj', 0), 'clinics', jsonb_build_object('list', l24, 'adj', 0),
        'emergency', jsonb_build_object('list', l24, 'adj', 0), 'dental', jsonb_build_object('list', l24, 'adj', 0), 'physio', jsonb_build_object('list', l24, 'adj', 0)),
      'tiers', '[[0,30000,3],[30000,50000,5],[50000,100000,7],[100000,null,10]]'::jsonb),
    -- صحة وان: no lab rule — «Cairo Curative Organization 2021 + 10 %» is not on live (reported); lab stays «الاستقبال هيأكد».
    jsonb_build_object('key', 'sehhaone', 'name', 'صحة وان', 'contract', '2fc8078a-9a37-41ed-a446-f5caf2b07ff4', 'entity', '956f2093-7f8d-4379-a67e-cf549ef32c25',
      'status', 'active', 'admin_fee', 3,
      'rules', jsonb_build_object('consult', jsonb_build_object('fixed', 200),
        'radiology', jsonb_build_object('list', l23, 'adj', 0), 'clinics', jsonb_build_object('list', l23, 'adj', 0),
        'emergency', jsonb_build_object('list', l23, 'adj', 0), 'dental', jsonb_build_object('list', l23, 'adj', 0), 'physio', jsonb_build_object('list', l23, 'adj', 0))),
    jsonb_build_object('key', 'misrhc', 'name', 'مصر هيلث كير', 'contract', '8463d86c-e84a-4aed-b419-a129d880440c', 'entity', '666bd1c9-0bde-481e-a44b-bfc8e840a935',
      'status', 'active', 'admin_fee', 3,
      'rules', jsonb_build_object('consult', jsonb_build_object('fixed', 300), 'lab', jsonb_build_object('list', l25, 'adj', 0),
        'radiology', jsonb_build_object('list', l25, 'adj', 0), 'clinics', jsonb_build_object('list', l25, 'adj', 0),
        'emergency', jsonb_build_object('list', l25, 'adj', 0), 'dental', jsonb_build_object('list', l23, 'adj', 0), 'physio', jsonb_build_object('list', l25, 'adj', 0)),
      'tiers', '[[200000,500000,1],[500000,1000000,2],[1000000,2000000,3],[2000000,null,4]]'::jsonb),
    jsonb_build_object('key', 'mednet', 'name', 'شركة ميد نت', 'contract', '1c1b0ccc-d948-4ed9-8989-97c47a37e636', 'entity', '53e36b00-e5f1-48f0-b90c-56f2b2e5eac6',
      'status', 'active', 'admin_fee', 5, 'start', '2026-09-01',
      'rules', jsonb_build_object('consult', jsonb_build_object('fixed', 170), 'lab', jsonb_build_object('list', l24, 'adj', 0),
        'radiology', jsonb_build_object('list', l24, 'adj', 0), 'clinics', jsonb_build_object('list', l24, 'adj', 0),
        'emergency', jsonb_build_object('list', l24, 'adj', 0), 'dental', jsonb_build_object('list', l24, 'adj', 0), 'physio', jsonb_build_object('list', l24, 'adj', 0))),
    -- new entities: contract created «negotiating» (activation stays with the financial manager / super admin)
    jsonb_build_object('key', 'medright', 'name', 'ميد رايت MedRight', 'new', true, 'start', '2026-09-01', 'status', 'negotiating', 'admin_fee', 0,
      'rules', jsonb_build_object('consult', jsonb_build_object('fixed', 200), 'lab', jsonb_build_object('list', l24, 'adj', -10),
        'radiology', jsonb_build_object('list', l24, 'adj', -10), 'clinics', jsonb_build_object('list', l24, 'adj', -10),
        'emergency', jsonb_build_object('list', l24, 'adj', -10), 'dental', jsonb_build_object('list', l24, 'adj', -10), 'physio', jsonb_build_object('list', l24, 'adj', -10)),
      'tiers', '[[0,10000,2],[10000,20000,3],[20000,30000,4],[30000,40000,5],[40000,50000,6],[50000,100000,7],[100000,null,8]]'::jsonb),
    jsonb_build_object('key', 'medmark', 'name', 'ميد مارك MedMark TPA', 'new', true, 'start', current_date, 'status', 'negotiating', 'admin_fee', 0,
      'rules', jsonb_build_object('consult', jsonb_build_object('list', sono, 'adj', -30), 'lab', jsonb_build_object('list', sono, 'adj', -30),
        'radiology', jsonb_build_object('list', sono, 'adj', -30), 'clinics', jsonb_build_object('list', sono, 'adj', -30),
        'emergency', jsonb_build_object('list', sono, 'adj', -30), 'dental', jsonb_build_object('list', sono, 'adj', -30), 'physio', jsonb_build_object('list', sono, 'adj', -30))));

  -- ------------------------------------------------------------------ guards: never twice, and only on the state read 2026-12-09
  if exists (select 1 from clinic_prices.rule_audit where details->>'ops' = ops_key) then
    raise exception 'شيت التعاقدات 2026-12-09 اتطبق قبل كده (rule_audit ops %) — مش هيتطبق تاني', ops_key;
  end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'contracting_incentive_tiers' and column_name = 'period_basis') then
    raise exception 'apply migration 20261210010000_contract_volume_tiers_yearly first (contracting_incentive_tiers.period_basis is missing)';
  end if;
  select user_id into uid from public.admins where id = rec_admin and active and role = 'super_admin' and user_id is not null;
  if uid is null then raise exception 'the owner''s super-admin account % is not active / signed in', rec_admin; end if;
  for x in select * from (values (l23, 'لائحة نقابة الأطباء 2023'), (l24, 'لائحة نقابة الأطباء 2024'), (l25, 'لائحة نقابة الأطباء 2025'),
                                 (l26, 'لائحة نقابة الأطباء 2026'), (sono, 'لائحة أسعار سونو 2026 — مرجع التعاقدات')) v(id, name) loop
    if not exists (select 1 from clinic_prices.lists where id = x.id and name = x.name and deleted_at is null and status in ('active', 'draft') and contract_id is null) then
      raise exception 'reference list «%» (%) is missing / renamed / deleted — re-read live before applying', x.name, x.id;
    end if;
  end loop;
  for c in select * from jsonb_array_elements(plan) loop
    if coalesce((c->>'new_contract')::boolean, false) then
      -- the entity keeps exactly its one cash contract (3bf596c1) until this script adds the deferred one
      select count(*) into n from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id
       where e.id = (c->>'entity')::uuid and e.name = c->>'name';
      if n <> 1 or not exists (select 1 from public.contracting_entity_contracts where id = '3bf596c1-5f16-4afe-bb08-13689191432c' and entity_id = (c->>'entity')::uuid
                                 and status = 'negotiating' and booking_billing_kind = 'discount' and admin_fee_percent = 0) then
        raise exception '«%» is not one cash contract (3bf596c1, negotiating, discount, admin 0) as read 2026-12-09 — re-read live', c->>'name';
      end if;
    elsif coalesce((c->>'new')::boolean, false) then
      select count(*) into n from public.contracting_entities
       where regexp_replace(lower(translate(name, 'أإآةى', 'اااهي')), '[^a-zء-ي]', '', 'g') ~ (case c->>'key' when 'medright' then '(medright|ميدرايت|مدرايت)' else '(medmark|ميدمارك|مدمارك)' end);
      if n > 0 then raise exception '«%» already exists on live — re-read before applying', c->>'name'; end if;
    else
      select count(*) into n from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id
       where k.id = (c->>'contract')::uuid and e.id = (c->>'entity')::uuid and e.name = c->>'name' and k.status = c->>'status' and k.admin_fee_percent = 0;
      if n <> 1 then raise exception 'contract % («%») is not in the state read 2026-12-09 (entity / status % / admin fee 0) — re-read live', c->>'contract', c->>'name', c->>'status'; end if;
      if c ? 'tiers' and exists (select 1 from public.contracting_incentive_tiers where entity_id = (c->>'entity')::uuid) then
        raise exception '«%» already has incentive tiers — re-read live', c->>'name';
      end if;
    end if;
  end loop;
  -- Press (a) cash: still the 2026-11-30 «Sono 2026 − 30 %» rules — kept as they are
  if (select count(*) from clinic_prices.contract_price_rules where contract_id = '3bf596c1-5f16-4afe-bb08-13689191432c' and source = 'list' and source_list_id = sono and adjust_percent = -30) <> 7 then
    raise exception 'نقابة الصحفيين (cash) rules are not the 7 «سونو 2026 − 30%%» rules read 2026-12-09 — re-read live';
  end if;
  if (select name from public.contracting_entities where id = amis_entity) is distinct from 'نقابة التجاريين' then
    raise exception 'entity % is not «نقابة التجاريين» any more — re-read live', amis_entity;
  end if;
  if not exists (select 1 from clinic_prices.lists where id = sehha_list and contract_id = '2fc8078a-9a37-41ed-a446-f5caf2b07ff4' and status = 'active' and deleted_at is null) then
    raise exception 'صحة وان own list % is not active / linked — re-read live', sehha_list;
  end if;

  -- own-list items (pinned ids / prices read live 2026-12-10)
  item_edits := jsonb_build_array(
    -- صحة وان: «كشف أسنان» 50 (sheet); the consult = 200 as in the sheet, overriding the list's 300 (owner 2026-12-10)
    jsonb_build_object('op', 'insert', 'list', sehha_list, 'service', dental_consult, 'to', 50, 'section', 'الكشف', 'label', 'كشف أسنان', 'why', 'sehha_dental_consult_50'),
    jsonb_build_object('op', 'update', 'list', sehha_list, 'item', '9e62ac51-f0e5-409f-ac0e-cfb2aba34561', 'from', 300, 'to', 200, 'why', 'sehha_consult_200'),
    jsonb_build_object('op', 'update', 'list', sehha_list, 'item', '45d80a0f-dde7-4476-9876-b9f7726acc19', 'from', 300, 'to', 200, 'why', 'sehha_consult_200'),
    jsonb_build_object('op', 'update', 'list', sehha_list, 'item', '8c967953-274f-4c69-9b33-524277d2c9af', 'from', 300, 'to', 200, 'why', 'sehha_consult_200'),
    -- physiotherapy, ONE organ = «جلسة علاج طبيعي» (SVC-0001166); 2 / 3+ organs: see the report (no catalog service for them yet)
    jsonb_build_object('op', 'insert', 'list', '85d30f15-4b99-4259-bf73-f6aa12ae81c2', 'service', physio_session, 'to', 130, 'section', '', 'label', 'جلسة علاج طبيعي — عضو واحد', 'why', 'misrhc_physio_1_organ_130'),
    jsonb_build_object('op', 'update', 'list', '204a6972-c817-4074-a1dd-c3ff1c8fc3b9', 'item', '5eb823f8-3ed4-4754-89aa-32ca2e2604e9', 'from', 60, 'to', 100, 'why', 'mednet_physio_1_organ_100'),
    -- side bug of the 10-28 import: «علاج طبيعي (نوعية واحدة) على ثلاثة أعضاء أو أكثر» 120 was matched to «جلسة كشف وتقييم علاج طبيعي»
    jsonb_build_object('op', 'delete', 'list', '204a6972-c817-4074-a1dd-c3ff1c8fc3b9', 'item', 'e1886f8b-c2a2-43c5-b351-798422ea83f0', 'from', 120, 'why', 'mismatched_3_organs_line'),
    jsonb_build_object('op', 'delete', 'list', '9a06e47f-ea94-4f0e-9585-310556696b0a', 'item', 'b59f6f40-8281-453c-ae06-d1d1f21bfcec', 'from', 120, 'why', 'mismatched_3_organs_line'));
  select coalesce(jsonb_agg(to_jsonb(xi)), '[]') into item_before from clinic_prices.items xi
   where xi.id in (select (xe->>'item')::uuid from jsonb_array_elements(item_edits) xe where xe ? 'item');
  for t in select * from jsonb_array_elements(item_edits) loop
    if t->>'op' = 'insert' then
      if exists (select 1 from clinic_prices.items where list_id = (t->>'list')::uuid and service_id = (t->>'service')::uuid) then
        raise exception 'list % already has service % — re-read live', t->>'list', t->>'service';
      end if;
    elsif not exists (select 1 from clinic_prices.items where id = (t->>'item')::uuid and list_id = (t->>'list')::uuid and fixed_price = (t->>'from')::numeric) then
      raise exception 'item % is not % on list % any more — re-read live', t->>'item', t->>'from', t->>'list';
    end if;
  end loop;
  if exists (select 1 from clinic_prices.items where id = 'e1886f8b-c2a2-43c5-b351-798422ea83f0' and service_id <> physio_assess)
     or exists (select 1 from clinic_prices.items where id = 'b59f6f40-8281-453c-ae06-d1d1f21bfcec' and service_id <> physio_assess) then
    raise exception 'the «كشف وتقييم علاج طبيعي» items changed service — re-read live';
  end if;
  if (select start_date from public.contracting_entity_contracts where id = '1c1b0ccc-d948-4ed9-8989-97c47a37e636') is distinct from date '2026-10-28' then
    raise exception 'شركة ميد نت contract start is not 2026-10-28 as read — re-read live';
  end if;

  -- physio by organs (owner 2026-12-10 «موافق ضيف»): two catalog services next to «جلسة علاج طبيعي»
  select * into base_svc from public.pricing_services where id = physio_session and active and canonical_code = 'SVC-0001166' and category = 'العلاج الطبيعي'
     and booking_enabled and booking_department = 'العلاج الطبيعي';
  if base_svc.id is null then raise exception '«جلسة علاج طبيعي» SVC-0001166 is not as read (active, العلاج الطبيعي, booking on) — re-read live'; end if;
  session_price := (clinic_prices.resolve_before_offer(physio_session, base_svc.base_price, least(current_date, date '2026-12-31'), null)->>'price')::numeric;
  if session_price is distinct from 500 or (select fixed_price from clinic_prices.items where list_id = sono and service_id = physio_session) is distinct from 500 then
    raise exception 'the Sono price of «جلسة علاج طبيعي» is % (expected 500 as read) — re-read live', session_price;
  end if;
  if exists (select 1 from public.pricing_services where regexp_replace(name, '\s+', ' ', 'g') ~ '^جلسة علاج طبيعي\s*[—-]\s*(عضوين|3 أعضاء)') then
    raise exception 'a «جلسة علاج طبيعي — عضوين / 3 أعضاء» service already exists — re-read live';
  end if;
  if exists (select 1 from public.contracting_entity_contracts where id = 'ee573998-675d-42d8-b0c8-710a1c762423' and price_list_id is not null)
     or exists (select 1 from clinic_prices.lists where name = 'قائمة أسعار لميتلس كير' and deleted_at is null) then
    raise exception 'لميتلس كير already has an own price list — re-read live';
  end if;

  insert into clinic_prices.rule_audit(actor_id, action, contract_id, details)
  values (rec_admin, 'contracts_excel', null, jsonb_build_object('ops', ops_key, 'step', 'start', 'source', 'SWNW_Contracts.xlsx (docs/contracts-excel @ 23bd9ff3)'));

  -- act as the owner for the screen's RPC
  perform set_config('request.jwt.claims', jsonb_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
  if public.my_admin_id() is distinct from rec_admin then raise exception 'could not act as the owner (my_admin_id = %)', public.my_admin_id(); end if;

  -- ------------------------------------------------------------------ 1. AMIS = نقابة التجاريين (one entity, display name)
  update public.contracting_entities set name = 'نقابة التجاريين (AMIS)', updated_at = now() where id = amis_entity;
  insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (rec_admin, 'contracts_excel', null,
    jsonb_build_object('ops', ops_key, 'step', 'rename', 'entity_id', amis_entity, 'old_name', 'نقابة التجاريين', 'new_name', 'نقابة التجاريين (AMIS)'));

  -- ------------------------------------------------------------------ 2. per contract: new entity / contract, start date, rules, admin fee,
  -- yearly cashback tiers
  for c in select * from jsonb_array_elements(plan) loop
    if coalesce((c->>'new')::boolean, false) or coalesce((c->>'new_contract')::boolean, false) then
      if coalesce((c->>'new')::boolean, false) then
        insert into public.contracting_entities(name, entity_type, category, created_by, notes)
        values (c->>'name', 'other', 'insurance', rec_admin, note) returning id into eid;
      else
        eid := (c->>'entity')::uuid;
      end if;
      insert into public.contracting_entity_contracts(entity_id, start_date, end_date, status, cashback_percent, booking_billing_kind, terms_notes, created_by)
      values (eid, (c->>'start')::date, null, 'negotiating', 0, 'insurer',
              coalesce(c->>'terms', case c->>'key'
                when 'medright' then 'آجل — لايحة نقابة الأطباء 2024 − 10%، الكشف 200، كاش باك سنوي للشركة حسب حجم التعامل (مرجع، مش خصم على السعر). بداية العقد سبتمبر 2026 (المالك 2026-12-10). '
                else 'آجل — لايحة سونو 2026 − 30%. تاريخ البداية مؤقت (يوم التطبيق) ونوع التعامل «آجل» محتاجين تأكيد قبل التفعيل. ' end) || note, rec_admin)
      returning id into kid;
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (rec_admin, 'contracts_excel', kid,
        jsonb_build_object('ops', ops_key, 'step', case when c ? 'new' then 'entity_contract_created' else 'second_contract_created' end, 'entity_id', eid, 'name', c->>'name'));
    else
      kid := (c->>'contract')::uuid; eid := (c->>'entity')::uuid;
      if c ? 'start' then
        insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (rec_admin, 'contracts_excel', kid,
          jsonb_build_object('ops', ops_key, 'step', 'start_date', 'old', (select start_date from public.contracting_entity_contracts where id = kid), 'new', c->>'start'));
        update public.contracting_entity_contracts set start_date = (c->>'start')::date, updated_at = now() where id = kid;
      end if;
    end if;

    for g in select jsonb_object_keys(c->'rules') loop
      spec := c->'rules'->g;
      perform public.contract_price_rules_command('set_rule', case when spec ? 'fixed'
        then jsonb_build_object('contract_id', kid, 'group_code', g, 'source', 'fixed', 'fixed_price', spec->'fixed', 'notes', note)
        else jsonb_build_object('contract_id', kid, 'group_code', g, 'source', 'list', 'source_list_id', spec->>'list',
                                'adjust_percent', spec->'adj', 'rounding', 1, 'notes', note) end);
    end loop;

    if (c->>'admin_fee')::numeric > 0 then
      perform public.contract_price_rules_command('set_admin_fee', jsonb_build_object('contract_id', kid, 'admin_fee_percent', (c->>'admin_fee')::numeric));
    end if;

    -- «Volume Discount» in the sheet = a YEARLY CASHBACK paid to the insurer at the end of the contract year on its volume (owner
    -- 2026-12-10). NOT a price discount: stored as reference tiers (period_basis 'yearly', preset_key 'insurer_yearly_cashback');
    -- prices never read them, the monthly settlement skips them (20261210010000), the accrual comes later.
    if c ? 'tiers' then
      i := 0;
      for t in select * from jsonb_array_elements(c->'tiers') loop
        i := i + 1;
        insert into public.contracting_incentive_tiers(entity_id, preset_key, min_amount, max_amount, rate_percent, sort_order, active, period_basis)
        values (eid, 'insurer_yearly_cashback', (t->>0)::numeric, nullif(t->>1, 'null')::numeric, (t->>2)::numeric, i, true, 'yearly');
      end loop;
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (rec_admin, 'contracts_excel', kid,
        jsonb_build_object('ops', ops_key, 'step', 'yearly_cashback_tiers', 'meaning', 'كاش باك سنوي للشركة حسب حجم التعامل — مرجع، مش خصم على السعر',
                           'entity_id', eid, 'tiers', c->'tiers'));
    end if;
  end loop;

  -- ------------------------------------------------------------------ 3. own-list items (an own-list item wins over the group rule).
  -- Same pattern as 20261127190000: audited 'owner_price_fix' with the row before, list revision bumped. Guarded above.
  for t in select * from jsonb_array_elements(item_edits) loop
    if t->>'op' = 'insert' then
      select id into sec from clinic_prices.sections where list_id = (t->>'list')::uuid and name = t->>'section';
      insert into clinic_prices.items(list_id, service_id, fixed_price, notes, section_id, external_name)
      values ((t->>'list')::uuid, (t->>'service')::uuid, (t->>'to')::numeric, note, sec, t->>'label');
    elsif t->>'op' = 'update' then
      update clinic_prices.items set fixed_price = (t->>'to')::numeric where id = (t->>'item')::uuid;
    else
      delete from clinic_prices.items where id = (t->>'item')::uuid;
    end if;
    insert into clinic_prices.audit(actor_id, action, list_id, details) values (rec_admin, 'owner_price_fix', (t->>'list')::uuid,
      jsonb_build_object('ops', ops_key, 'step', t->>'why', 'edit', t,
                         'before', (select xb from jsonb_array_elements(item_before) xb where xb->>'id' = t->>'item')));
  end loop;
  update clinic_prices.lists set revision = revision + 1 where id in (select (xe->>'list')::uuid from jsonb_array_elements(item_edits) xe);

  -- ------------------------------------------------------------------ 4. physio by organs: «جلسة علاج طبيعي — عضوين» / «— 3 أعضاء أو أكثر»
  -- Same creation as 20261201010000 (CBC): a pricing service copying «جلسة علاج طبيعي»'s category, booking department, minutes,
  -- supplies and unit; base price = 2× / 3× the Sono session price (the center list «قائمة أسعار سونو / دار النقاهة» has fallback
  -- 'base', so this IS the Sono cash price); next free 7-digit booking code; canonical code by the catalog trigger. Reception picks
  -- them up on its next load (clinic_reception.sync_catalog). Also items in the frozen «لائحة أسعار سونو 2026 — مرجع التعاقدات»
  -- (1,000 / 1,500) so the contracts priced on it (MediConsult, MEDI Card, selektiv, AMIS, Press cash, MedMark) price them too.
  select lpad((max(booking_code::bigint) + 1)::text, 7, '0') into code2 from public.pricing_services where booking_code ~ '^[0-9]{7}$';
  code3 := lpad((code2::bigint + 1)::text, 7, '0');
  insert into public.pricing_services(name, category, base_price, supplies_used, profit_margin_percent, active, booking_enabled, canonical_unit, created_by,
                                      booking_code, booking_department, booking_minutes, booking_requires_device)
  values ('جلسة علاج طبيعي — عضوين', base_svc.category, 2 * session_price, base_svc.supplies_used, base_svc.profit_margin_percent, true, true, base_svc.canonical_unit, rec_admin,
          code2, base_svc.booking_department, base_svc.booking_minutes, base_svc.booking_requires_device)
  returning id into svc2;
  insert into public.pricing_services(name, category, base_price, supplies_used, profit_margin_percent, active, booking_enabled, canonical_unit, created_by,
                                      booking_code, booking_department, booking_minutes, booking_requires_device)
  values ('جلسة علاج طبيعي — 3 أعضاء أو أكثر', base_svc.category, 3 * session_price, base_svc.supplies_used, base_svc.profit_margin_percent, true, true, base_svc.canonical_unit, rec_admin,
          code3, base_svc.booking_department, base_svc.booking_minutes, base_svc.booking_requires_device)
  returning id into svc3;
  insert into clinic_prices.items(list_id, service_id, fixed_price, notes, external_name)
  values (sono, svc2, 2 * session_price, note || ' — 2 × جلسة علاج طبيعي', 'جلسة علاج طبيعي — عضوين'),
         (sono, svc3, 3 * session_price, note || ' — 3 × جلسة علاج طبيعي', 'جلسة علاج طبيعي — 3 أعضاء أو أكثر');
  update clinic_prices.lists set revision = revision + 1 where id = sono;
  insert into clinic_prices.audit(actor_id, action, list_id, details) values (rec_admin, 'physio_organ_services', sono,
    jsonb_build_object('ops', ops_key, 'owner', '2026-12-10 «موافق ضيف»', 'services', jsonb_build_array(
      jsonb_build_object('id', svc2, 'booking_code', code2, 'base_price', 2 * session_price),
      jsonb_build_object('id', svc3, 'booking_code', code3, 'base_price', 3 * session_price)),
      'copied_from', physio_session, 'department', base_svc.booking_department, 'minutes', base_svc.booking_minutes));

  -- لميتلس كير: its own list, like the other companies' lists (reference, fixed, fallback block, linked to the contract) — DRAFT and
  -- link «pending» while the contract is «negotiating»: «تفعيل العقد» (financial manager / super admin) approves both in one step
  -- (public.contracting_contract_activate → clinic_prices.decide_list), no second reviewer.
  insert into clinic_prices.lists(name, version, contract_id, mode, fallback, discount_percent, discount_amount, valid_from, valid_to, notes, status, created_by,
                                  list_kind, issue_year, application_year)
  values ('قائمة أسعار لميتلس كير', 1, 'ee573998-675d-42d8-b0c8-710a1c762423', 'fixed', 'block', 0, 0, date '2026-07-28', date '2027-07-27',
          'أسعار العلاج الطبيعي بعدد الأعضاء من شيت التعاقدات (عضو 110 / عضوين 150 / 3 أعضاء أو أكثر 180). باقي الخدمات من قواعد العقد (لايحة نقابة الأطباء 2023). ' || note,
          'draft', rec_admin, 'reference', 2026, 2026)
  returning id into lim_list;
  update public.contracting_entity_contracts set price_list_id = lim_list, price_list_link_status = 'pending', price_list_linked_by = rec_admin, updated_at = now()
   where id = 'ee573998-675d-42d8-b0c8-710a1c762423';
  insert into clinic_prices.audit(actor_id, action, list_id, details) values (rec_admin, 'contract_list_created', lim_list,
    jsonb_build_object('ops', ops_key, 'contract_id', 'ee573998-675d-42d8-b0c8-710a1c762423', 'status', 'draft', 'link', 'pending'));

  -- per-organ contract prices on the own lists (the one-organ item of صحة وان / مصر هيلث كير / ميد نت is in item_edits above)
  physio_items := jsonb_build_array(
    jsonb_build_array(lim_list, physio_session, 110), jsonb_build_array(lim_list, svc2, 150), jsonb_build_array(lim_list, svc3, 180),
    jsonb_build_array(sehha_list, svc2, 130), jsonb_build_array(sehha_list, svc3, 250),
    jsonb_build_array('85d30f15-4b99-4259-bf73-f6aa12ae81c2'::uuid, svc2, 180), jsonb_build_array('85d30f15-4b99-4259-bf73-f6aa12ae81c2'::uuid, svc3, 200),
    jsonb_build_array('204a6972-c817-4074-a1dd-c3ff1c8fc3b9'::uuid, svc2, 120), jsonb_build_array('204a6972-c817-4074-a1dd-c3ff1c8fc3b9'::uuid, svc3, 120));
  for t in select * from jsonb_array_elements(physio_items) loop
    insert into clinic_prices.items(list_id, service_id, fixed_price, notes, external_name)
    values ((t->>0)::uuid, (t->>1)::uuid, (t->>2)::numeric, note,
            case (t->>1)::uuid when physio_session then 'جلسة علاج طبيعي — عضو واحد' when svc2 then 'جلسة علاج طبيعي — عضوين' else 'جلسة علاج طبيعي — 3 أعضاء أو أكثر' end);
    insert into clinic_prices.audit(actor_id, action, list_id, details) values (rec_admin, 'owner_price_fix', (t->>0)::uuid,
      jsonb_build_object('ops', ops_key, 'step', 'physio_by_organs', 'service_id', t->>1, 'price', (t->>2)::numeric));
  end loop;
  update clinic_prices.lists set revision = revision + 1
   where id in (sehha_list, '85d30f15-4b99-4259-bf73-f6aa12ae81c2', '204a6972-c817-4074-a1dd-c3ff1c8fc3b9');

  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  raise notice 'contracts_excel: applied';
end $cx$;

commit;
