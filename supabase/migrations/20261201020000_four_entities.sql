-- Four entities from the contracts sheet that are not on live (owner «نفّذ» 2026-12-01, relayed by main 7):
--   عناية Enaya        insurance, deferred ('insurer'), 2026-07-27 → 2027-07-26 (sheet)   rules: «لائحة نقابة الأطباء 2026» ± 0
--   عناية مصر          insurance, NOT in the sheet's company list: start = apply date, no end, deferred assumed  rules: «… 2026» ± 0
--                      (it may be the same company as عناية Enaya — flagged in terms_notes; confirm before activation)
--   لميتلس كير         insurance, deferred, 2026-07-28 → 2027-07-27 (sheet)                rules: «لائحة نقابة الأطباء 2023» ± 0
--   selektiv           sheet type «أخرى» → category insurance (reception offers only insurance / unions / clubs), cash
--                      ('discount'), 2026-07-15 → 2027-07-14 (sheet)                         rules: «لائحة أسعار سونو 2026 — مرجع التعاقدات» − 20 %
-- Seven outpatient group rules each, rounding 1 EGP. Contracts are created «negotiating» (activation stays with the financial manager).
-- Duplicate guard: an entity whose folded name equals the key is reused (never duplicated); any OTHER live entity whose name looks
-- like one of these (عنايه / enaya / لميتلس / limitless / selektiv / سيلكت) stops the migration so a person decides.
-- The syndicate lists 2026 / 2023 are still DRAFT: the rules point at them, but a service has no price until the list is activated.
-- Audit: clinic_prices.rule_audit (details.migration '20261201020000'). Idempotent. Rollback: supabase/rollbacks/20261201020000_four_entities.rollback.sql
begin;
do $$
declare
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  x record; lid uuid; eid uuid; kid uuid; n int; g text; r clinic_prices.contract_price_rules%rowtype; nr clinic_prices.contract_price_rules%rowtype;
  grps constant text[] := array['consult', 'lab', 'radiology', 'clinics', 'emergency', 'dental', 'physio'];
  near text;
begin
  if actor is null then raise exception 'no actor for the audit'; end if;
  -- near-duplicates already on live (anything that looks like one of the four but is not exactly it)
  select string_agg(name, '، ') into near from public.contracting_entities
   where (lower(translate(name, 'أإآةى', 'اااهي')) ~ '(عنايه|enaya|لميتلس|limitless|selektiv|سيلكت|سليكت)')
     and regexp_replace(lower(translate(name, 'أإآةى', 'اااهي')), '\s+', '', 'g') not in ('عنايهenaya', 'عنايهمصر', 'لميتلسكير', 'selektiv');
  if near is not null then raise exception 'similar entities already on live: % — a person must decide before this runs', near; end if;

  for x in select * from (values
      ('عناية Enaya', 'عنايهenaya', 'insurance', 'insurer', date '2026-07-27', date '2027-07-26', 'لائحة نقابة الأطباء 2026', 0::numeric,
       'آجل — لايحة نقابة الأطباء 2026 (شيت التعاقدات + المالك 2026-12-01). نسبة تحمّل المريض من 5 لـ25% حسب الكارنيه. المطالبة شهري.'),
      ('عناية مصر', 'عنايهمصر', 'insurance', 'insurer', null::date, null::date, 'لائحة نقابة الأطباء 2026', 0,
       'لايحة نقابة الأطباء 2026 (المالك 2026-12-01). ⚠ مش في قايمة شركات الشيت: تاريخ البداية مؤقت (يوم التطبيق)، ومفيش نهاية، والدفع آجل افتراضي — وممكن تكون نفس «عناية Enaya». أكّد قبل التفعيل.'),
      ('لميتلس كير', 'لميتلسكير', 'insurance', 'insurer', date '2026-07-28', date '2027-07-27', 'لائحة نقابة الأطباء 2023', 0,
       'آجل — لايحة نقابة الأطباء 2023 (شيت التعاقدات + المالك 2026-12-01). المطالبة شهري.'),
      ('selektiv', 'selektiv', 'insurance', 'discount', date '2026-07-15', date '2027-07-14', 'لائحة أسعار سونو 2026 — مرجع التعاقدات', -20,
       'نقدي — لايحة سونو 2026 − 20% (شيت التعاقدات + المالك 2026-12-01). نوعها في الشيت «أخرى»؛ متسجّلة تأمين علشان تظهر في الاستقبال.')
    ) v(name, key, category, kind, s, en, list_name, pct, note)
  loop
    select count(*) into n from clinic_prices.lists where name = x.list_name and contract_id is null and deleted_at is null and status in ('active', 'draft');
    if n <> 1 then raise exception 'list «%» must exist exactly once (found %)', x.list_name, n; end if;
    select id into lid from clinic_prices.lists where name = x.list_name and contract_id is null and deleted_at is null and status in ('active', 'draft');

    select count(*) into n from public.contracting_entities where regexp_replace(lower(translate(name, 'أإآةى', 'اااهي')), '\s+', '', 'g') = x.key;
    if n > 1 then raise exception 'more than one «%» — stop', x.name; end if;
    select id into eid from public.contracting_entities where regexp_replace(lower(translate(name, 'أإآةى', 'اااهي')), '\s+', '', 'g') = x.key;
    if eid is null then
      insert into public.contracting_entities(name, entity_type, category, created_by) values (x.name, 'other', x.category, actor) returning id into eid;
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'entity_setup', null,
        jsonb_build_object('migration', '20261201020000', 'step', 'entity_created', 'entity_id', eid, 'name', x.name));
    end if;

    kid := null;
    select k.id into kid from public.contracting_entity_contracts k where k.entity_id = eid and k.status in ('active', 'negotiating')
     order by (k.status = 'active') desc, k.start_date desc limit 1;
    if kid is null then
      insert into public.contracting_entity_contracts(entity_id, start_date, end_date, status, cashback_percent, booking_billing_kind, terms_notes, created_by)
      values (eid, coalesce(x.s, current_date), x.en, 'negotiating', 0, x.kind, x.note, actor) returning id into kid;
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'entity_setup', kid,
        jsonb_build_object('migration', '20261201020000', 'step', 'contract_created', 'entity_id', eid, 'name', x.name));
    end if;

    foreach g in array grps loop
      r := null;
      select * into r from clinic_prices.contract_price_rules where contract_id = kid and group_code = g;
      if r.id is not null and r.source = 'list' and r.source_list_id = lid and r.adjust_percent = x.pct and r.rounding = 1 then continue; end if;
      insert into clinic_prices.contract_price_rules(contract_id, group_code, source, source_list_id, fixed_price, adjust_percent, rounding, notes, created_by)
      values (kid, g, 'list', lid, null, x.pct, 1, x.list_name || case when x.pct = 0 then '' else ' ' || x.pct || '%' end || ' (المالك 2026-12-01)', actor)
      on conflict (contract_id, group_code) do update set source = 'list', source_list_id = excluded.source_list_id, fixed_price = null,
        adjust_percent = excluded.adjust_percent, rounding = 1, notes = excluded.notes, updated_by = actor, updated_at = now()
      returning * into nr;
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'rule_import', kid,
        jsonb_build_object('migration', '20261201020000', 'step', 'rule', 'entity', x.name, 'group_code', g,
          'old', case when r.id is null then null else to_jsonb(r) end, 'new', to_jsonb(nr)));
    end loop;
    raise notice '«%»: entity %, contract % (negotiating), rules on «%» %', x.name, eid, kid, x.list_name, x.pct;
  end loop;
end $$;
commit;
