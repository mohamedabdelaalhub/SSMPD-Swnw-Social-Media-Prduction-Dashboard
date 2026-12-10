-- OWNER ORDER (2026-12-09, main chat, verbatim): «حدث التعاقادات علي الملف» — the file is the owner's SWNW_Contracts.xlsx
-- (branch docs/contracts-excel @ 23bd9ff3, contracts/SWNW_Contracts.xlsx); his answers on its open points came through main chat 8
-- (volume discounts are YEARLY; AMIS = نقابة التجاريين; Press's «Sono − 30 % cash» is wrong; leave Engineers / Misr Life as they are).
-- Ops 2026-12-09 — insurance / company contracts brought to the sheet. Data only; needs migration 20261210010000 (yearly tiers) first.
--   نقابة الصحفيين   7 groups → لائحة نقابة الأطباء 2026 (was Sono 2026 − 30 %), admin fee 5 %
--   لميتلس كير      consult fixed 200 (other groups already syndicate 2023), admin 5 %, yearly tiers 50k–100k 2 % · >100k 3 %
--   ميدي كونسلت     admin 1 % (rules = Sono 2026 − 30 % already)
--   ميد شور         syndicate 2024, consult fixed 200, admin 5 %, yearly 0–30k 3 · 30–50k 5 · 50–100k 7 · >100k 10 %
--   صحة وان         syndicate 2023, consult fixed 200, «كشف أسنان» 50 (own-list item), admin 3 %; NO lab rule (Cairo Curative 2021 list
--                   is not on live)
--   مصر هيلث كير    syndicate 2025, dental → syndicate 2023, consult fixed 300 («كشف أسنان» 50 already on its list), admin 3 %,
--                   yearly 200k–500k 1 · 500k–1M 2 · 1M–2M 3 · >2M 4 %
--   شركة ميد نت     syndicate 2024, consult fixed 170 («كشف أسنان» 30 already on its list), admin 5 %
--   ميد رايت MedRight      NEW: syndicate 2024 − 10 %, consult fixed 200, yearly 0–10k 2 … >100k 8 %   (contract «negotiating»)
--   ميد مارك MedMark TPA   NEW: Sono 2026 reference − 30 %                                              (contract «negotiating»)
--   نقابة التجاريين → «نقابة التجاريين (AMIS)» (same entity, contract and rules)
--   Untouched: ميد كارد, selektiv, عناية, مشروع علاج نقابة الأطباء, نقابة المهندسين, مصر لتامينات الحياة, every other contract.
-- NOT expressible / waiting (see the report): physiotherapy by number of organs (no such services in the catalog), صحة وان lab
-- (Cairo Curative 2021 list missing), the syndicate lists 2023–2026 are still DRAFT (their rules price nothing until activated),
-- own-list items that beat the fixed consult (صحة وان 300; psychiatry 300 / 250), the yearly discount is stored but not computed.
-- Rules / admin fees: public.contract_price_rules_command (the contracts screen's RPC) as the owner's super-admin account
-- (request.jwt.claims). Entities, contracts, tiers, the list item and the rename: direct writes, each in clinic_prices.rule_audit
-- (action 'contracts_excel', details.ops '20261209_contracts_excel') / clinic_prices.audit.
-- Guards: refuses if details.ops '20261209_contracts_excel' is already in rule_audit (never twice), or if anything differs from the
-- state read on live 2026-12-09 (pinned ids, statuses, admin fees 0, no tiers, Press still Sono − 30 %, MedRight/MedMark absent …).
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
  sehha_list constant uuid := '0f6bee47-14e3-4a5a-b53e-e2843ad203e5';      -- قائمة أسعار صحة وان (own list, active, linked)
  amis_entity constant uuid := '1f597410-ce50-445b-8539-70ef565362b5';
  grps constant text[] := array['consult', 'lab', 'radiology', 'clinics', 'emergency', 'dental', 'physio'];
  -- contract → entity, expected status, admin fee, rules {group: {list, adj} | {fixed}}; a group left out of "rules" is not touched
  plan jsonb;
  uid uuid; c jsonb; g text; spec jsonb; kid uuid; eid uuid; n int; sec uuid; x record; t jsonb; i int;
begin
  plan := jsonb_build_array(
    jsonb_build_object('key', 'press', 'name', 'نقابة الصحفيين', 'contract', '3bf596c1-5f16-4afe-bb08-13689191432c', 'entity', 'bbe11a38-cf2f-4408-9358-434ba5a6a6bc',
      'status', 'negotiating', 'admin_fee', 5,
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
      'status', 'active', 'admin_fee', 5,
      'rules', jsonb_build_object('consult', jsonb_build_object('fixed', 170), 'lab', jsonb_build_object('list', l24, 'adj', 0),
        'radiology', jsonb_build_object('list', l24, 'adj', 0), 'clinics', jsonb_build_object('list', l24, 'adj', 0),
        'emergency', jsonb_build_object('list', l24, 'adj', 0), 'dental', jsonb_build_object('list', l24, 'adj', 0), 'physio', jsonb_build_object('list', l24, 'adj', 0))),
    -- new entities: contract created «negotiating» (activation stays with the financial manager / super admin)
    jsonb_build_object('key', 'medright', 'name', 'ميد رايت MedRight', 'new', true, 'status', 'negotiating', 'admin_fee', 0,
      'rules', jsonb_build_object('consult', jsonb_build_object('fixed', 200), 'lab', jsonb_build_object('list', l24, 'adj', -10),
        'radiology', jsonb_build_object('list', l24, 'adj', -10), 'clinics', jsonb_build_object('list', l24, 'adj', -10),
        'emergency', jsonb_build_object('list', l24, 'adj', -10), 'dental', jsonb_build_object('list', l24, 'adj', -10), 'physio', jsonb_build_object('list', l24, 'adj', -10)),
      'tiers', '[[0,10000,2],[10000,20000,3],[20000,30000,4],[30000,40000,5],[40000,50000,6],[50000,100000,7],[100000,null,8]]'::jsonb),
    jsonb_build_object('key', 'medmark', 'name', 'ميد مارك MedMark TPA', 'new', true, 'status', 'negotiating', 'admin_fee', 0,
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
    if coalesce((c->>'new')::boolean, false) then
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
  -- Press: still the 2026-11-30 «Sono 2026 − 30 %» rules this sheet corrects
  if (select count(*) from clinic_prices.contract_price_rules where contract_id = '3bf596c1-5f16-4afe-bb08-13689191432c' and source = 'list' and source_list_id = sono and adjust_percent = -30) <> 7 then
    raise exception 'نقابة الصحفيين rules are not the 7 «سونو 2026 − 30%%» rules read 2026-12-09 — re-read live';
  end if;
  if (select name from public.contracting_entities where id = amis_entity) is distinct from 'نقابة التجاريين' then
    raise exception 'entity % is not «نقابة التجاريين» any more — re-read live', amis_entity;
  end if;
  if exists (select 1 from clinic_prices.items where list_id = sehha_list and service_id = dental_consult) then
    raise exception 'صحة وان list already has «كشف الأسنان» — re-read live';
  end if;
  if not exists (select 1 from clinic_prices.lists where id = sehha_list and contract_id = '2fc8078a-9a37-41ed-a446-f5caf2b07ff4' and status = 'active' and deleted_at is null) then
    raise exception 'صحة وان own list % is not active / linked — re-read live', sehha_list;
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

  -- ------------------------------------------------------------------ 2. per contract: new entity / contract, rules, admin fee, tiers
  for c in select * from jsonb_array_elements(plan) loop
    if coalesce((c->>'new')::boolean, false) then
      insert into public.contracting_entities(name, entity_type, category, created_by, notes)
      values (c->>'name', 'other', 'insurance', rec_admin, note) returning id into eid;
      insert into public.contracting_entity_contracts(entity_id, start_date, end_date, status, cashback_percent, booking_billing_kind, terms_notes, created_by)
      values (eid, current_date, null, 'negotiating', 0, 'insurer',
              case c->>'key' when 'medright' then 'آجل — لايحة نقابة الأطباء 2024 − 10%، الكشف 200، خصم كمية سنوي. ' else 'آجل — لايحة سونو 2026 − 30%. ' end
              || 'تاريخ البداية مؤقت (يوم التطبيق) ونوع التعامل «آجل» محتاجين تأكيد قبل التفعيل. ' || note, rec_admin)
      returning id into kid;
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (rec_admin, 'contracts_excel', kid,
        jsonb_build_object('ops', ops_key, 'step', 'entity_contract_created', 'entity_id', eid, 'name', c->>'name'));
    else
      kid := (c->>'contract')::uuid; eid := (c->>'entity')::uuid;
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

    if c ? 'tiers' then
      i := 0;
      for t in select * from jsonb_array_elements(c->'tiers') loop
        i := i + 1;
        insert into public.contracting_incentive_tiers(entity_id, preset_key, min_amount, max_amount, rate_percent, sort_order, active, period_basis)
        values (eid, null, (t->>0)::numeric, nullif(t->>1, 'null')::numeric, (t->>2)::numeric, i, true, 'yearly');
      end loop;
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (rec_admin, 'contracts_excel', kid,
        jsonb_build_object('ops', ops_key, 'step', 'yearly_tiers', 'entity_id', eid, 'tiers', c->'tiers'));
    end if;
  end loop;

  -- ------------------------------------------------------------------ 3. صحة وان «كشف أسنان 50» on its own list (an exception wins over the
  -- consult group's fixed 200). Same pattern as 20261127190000: audited 'owner_price_fix', list revision bumped.
  select id into sec from clinic_prices.sections where list_id = sehha_list and name = 'الكشف';
  insert into clinic_prices.items(list_id, service_id, fixed_price, notes, section_id, external_name)
  values (sehha_list, dental_consult, 50, note, sec, 'كشف أسنان');
  insert into clinic_prices.audit(actor_id, action, list_id, details) values (rec_admin, 'owner_price_fix', sehha_list,
    jsonb_build_object('ops', ops_key, 'step', 'dental_consult_50', 'service_id', dental_consult, 'new_price', 50));
  update clinic_prices.lists set revision = revision + 1 where id = sehha_list;

  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  raise notice 'contracts_excel: applied';
end $cx$;

commit;
