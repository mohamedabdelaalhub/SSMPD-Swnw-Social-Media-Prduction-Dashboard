-- Contract group price rules — the part that does NOT wait for any syndicate list (owner 2026-11-29, relayed by main chat 7).
-- Dr. Dina (via the owner): «أي حاجة هتترتبط دلوقتي بلايحة سونو قصدنا لايحة سونو 2026» — Sono 2027 is being prepared this month and
-- must not move these companies' prices by itself. So:
--   1. Freeze the Sono 2026 prices as a REFERENCE list «لائحة أسعار سونو 2026 — مرجع التعاقدات» (list_kind 'reference', active,
--      no contract): one fixed item per active service = the Sono cash price on the apply date (clinic_prices.resolve_before_offer, no
--      contract, no offers; a date in 2027 is clamped to 2026-12-31). Reference lists are date-independent, so the list keeps pricing
--      after 2026, and the cash price / the Sono 2027 list are untouched. A service added later has no item: reception confirms it
--      («الخدمة مالهاش سعر في لايحة المصدر») until someone adds it to this list.
--   2. Every outpatient group (consult, lab, radiology, clinics, emergency, dental, physio) = that list ± percent, rounded to 1 EGP:
--        «نقابة التجاريين»  الكشف −50 %, every other group −30 %
--        «ميد كارد»          −25 % (cash, 10 % cashback — contract terms in 20261130010000)
--        «ميدي كونسلت»       −30 % (deferred, 2026-09-01 → 2027-09-01 — contract terms in 20261130010000)
--        «selektiv»          −20 % (not on live yet: skipped with a NOTICE until the entity exists)
-- Admin fees are NOT written (owner: a percent per contract by agreement, entered by finance from the contract screen).
-- Waiting (NOT here): rules that read the syndicate reference lists; union patient shares (Dr. Dina).
-- Needs 20261129020000 (#993, services → groups) and 20261130010000 first: a rule only prices services that have a group, so without
-- the mapping every service of these contracts would read «مش في العقد». The migration stops if no active service has a group.
-- Rules change prices only on an ACTIVE contract (clinic_prices.resolve_contract_rules); ميد كارد /
-- ميدي كونسلت stay «negotiating» until the financial manager activates them.
-- Written directly (a migration has no logged-in admin for contract_price_rules_command); every write is recorded in
-- clinic_prices.rule_audit (action 'rule_import', details.migration '20261130020000'). Idempotent.
-- Rollback: supabase/rollbacks/20261130020000_contract_rules_sono_discounts.rollback.sql
begin;
do $$
declare
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  list_name constant text := 'لائحة أسعار سونو 2026 — مرجع التعاقدات';
  on_date constant date := least(current_date, date '2026-12-31');
  lid uuid; s record; p numeric; items int := 0; no_price int := 0;
  x record; g text; pct numeric; n int; kid uuid; r clinic_prices.contract_price_rules%rowtype; nr clinic_prices.contract_price_rules%rowtype;
  done int := 0; same int := 0;
  grps constant text[] := array['consult', 'lab', 'radiology', 'clinics', 'emergency', 'dental', 'physio'];
begin
  if actor is null then raise exception 'no actor for the audit'; end if;
  if (select count(*) from clinic_prices.service_groups where code = any(grps) and scope = 'outpatient') <> 7 then raise exception 'service groups missing'; end if;
  select count(*) into n from public.pricing_services ps where ps.active and clinic_prices.service_group(ps.id) = any(grps);
  if n = 0 then raise exception 'no active service is mapped to a contract group — apply 20261129020000 (service group mapping) first'; end if;
  raise notice 'active services with an outpatient group: %, without a group (will read «مش في العقد»): %', n,
    (select count(*) from public.pricing_services ps where ps.active and clinic_prices.service_group(ps.id) is null);

  -- 1. the frozen Sono 2026 reference list
  select count(*) into n from clinic_prices.lists where name = list_name and deleted_at is null;
  if n > 1 then raise exception 'more than one «%» — stop', list_name; end if;
  select id into lid from clinic_prices.lists where name = list_name and deleted_at is null;
  if lid is null then
    insert into clinic_prices.lists(name, version, contract_id, mode, fallback, valid_from, valid_to, notes, status, created_by, reviewed_by,
                                    review_note, list_kind, issue_year, application_year)
    values (list_name, coalesce((select max(version) from clinic_prices.lists where name = list_name), 0) + 1, null, 'fixed', 'block',
            date '2026-01-01', date '2026-12-31',
            'أسعار سونو 2026 متجمّدة يوم ' || to_char(on_date, 'YYYY-MM-DD') || ' — مصدر قواعد تسعير التعاقدات (د. دينا والمالك 2026-11-29). مش لايحة الكاش.',
            'active', actor, actor, 'migration 20261130020000', 'reference', 2026, 2026)
    returning id into lid;
    for s in select id, base_price from public.pricing_services where active order by id loop
      begin
        p := (clinic_prices.resolve_before_offer(s.id, s.base_price, on_date, null)->>'price')::numeric;
      exception when others then p := null;
      end;
      if p is null or p <= 0 then no_price := no_price + 1; continue; end if;
      insert into clinic_prices.items(list_id, service_id, fixed_price) values (lid, s.id, round(p, 2));
      items := items + 1;
    end loop;
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'rule_import', null,
      jsonb_build_object('migration', '20261130020000', 'step', 'list_created', 'list_id', lid, 'name', list_name, 'on_date', on_date,
                         'items', items, 'services_without_price', no_price));
    raise notice 'reference list «%» created: % item(s), % active service(s) without a Sono price skipped', list_name, items, no_price;
  else
    raise notice 'reference list «%» already exists (% item(s)) — reused, not re-frozen', list_name, (select count(*) from clinic_prices.items where list_id = lid);
  end if;

  -- 2. the group rules on that list
  for x in select * from (values
      ('نقابة التجاريين', 'نقابهالتجاريين', -50::numeric, -30::numeric, 'المالك 2026-11-29: الكشف − 50%، الباقي − 30% من لايحة سونو 2026'),
      ('ميد كارد', 'ميدكارد', -25, -25, 'المالك 2026-11-29: لايحة سونو 2026 − 25% (نقدي + كاش باك 10%)'),
      ('ميدي كونسلت', 'ميديكونسلت', -30, -30, 'المالك 2026-11-29: لايحة سونو 2026 − 30% (آجل)'),
      ('selektiv', 'selektiv', -20, -20, 'المالك 2026-11-29: لايحة سونو 2026 − 20%')) v(name, key, consult_pct, other_pct, note)
  loop
    select count(*) into n from public.contracting_entities where regexp_replace(lower(translate(name, 'أإآةى', 'اااهي')), '\s+', '', 'g') = x.key;
    if n > 1 then raise exception 'more than one entity named «%» — stop', x.name; end if;
    if n = 0 then raise notice 'skip «%»: entity not on live', x.name; continue; end if;
    kid := null;
    select k.id into kid from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id
     where regexp_replace(lower(translate(e.name, 'أإآةى', 'اااهي')), '\s+', '', 'g') = x.key and k.status in ('active', 'negotiating')
     order by (k.status = 'active') desc, k.start_date desc limit 1;
    if kid is null then raise notice 'skip «%»: no active / negotiating contract', x.name; continue; end if;
    foreach g in array grps loop
      pct := case when g = 'consult' then x.consult_pct else x.other_pct end;
      r := null;
      select * into r from clinic_prices.contract_price_rules where contract_id = kid and group_code = g;
      if r.id is not null and r.source = 'list' and r.source_list_id = lid and r.adjust_percent = pct and r.rounding = 1 then same := same + 1; continue; end if;
      insert into clinic_prices.contract_price_rules(contract_id, group_code, source, source_list_id, fixed_price, adjust_percent, rounding, notes, created_by)
      values (kid, g, 'list', lid, null, pct, 1, x.note, actor)
      on conflict (contract_id, group_code) do update set source = 'list', source_list_id = excluded.source_list_id, fixed_price = null,
        adjust_percent = excluded.adjust_percent, rounding = 1, notes = excluded.notes, updated_by = actor, updated_at = now()
      returning * into nr;
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'rule_import', kid,
        jsonb_build_object('migration', '20261130020000', 'step', 'rule', 'entity', x.name, 'group_code', g,
          'old', case when r.id is null then null else to_jsonb(r) end, 'new', to_jsonb(nr)));
      done := done + 1;
    end loop;
  end loop;
  raise notice 'contract_rules_sono_discounts: % rule(s) written, % already identical', done, same;
end $$;
commit;
