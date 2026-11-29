-- Contract group price rules — the part that does NOT wait for any syndicate list (owner 2026-11-29, relayed by main chat 7).
-- Every outpatient group (consult, lab, radiology, clinics, emergency, dental, physio) = Sono price (center) ± percent, rounded to 1 EGP:
--   «نقابة التجاريين»  الكشف −50 %, every other group −30 %
--   «ميد كارد»          −25 % (cash, 10 % cashback — contract terms set by 20261130010000)
--   «ميدي كونسلت»       −30 % (deferred — contract terms set by 20261130010000)
--   «selektiv»          −20 % (not on live yet: skipped with a NOTICE until the entity exists)
-- Waiting (NOT here): rules that read the syndicate reference lists (مشروع علاج نقابة الأطباء, ميد شور, ميد نت, صحة وان, مصر هيلث كير,
-- عناية, لميتلس كير, الصحفيين, عناية مصر) — those lists are not imported yet; admin fees (Mahmoud); union patient shares (Dina).
-- Needs 20261130010000 first (it creates ميد كارد / ميدي كونسلت). Rules only change prices on an ACTIVE contract
-- (clinic_prices.resolve_contract_rules); ميد كارد / ميدي كونسلت stay «negotiating» until the financial manager activates them.
-- Writes clinic_prices.contract_price_rules directly (a migration has no logged-in admin for contract_price_rules_command) and records
-- every write in clinic_prices.rule_audit (action 'rule_import', details.migration '20261130020000', old row + new row).
-- Idempotent: an identical rule is left alone. Rollback: supabase/rollbacks/20261130020000_contract_rules_sono_discounts.rollback.sql
begin;
do $$
declare
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  x record; g text; pct numeric; n int; kid uuid; r clinic_prices.contract_price_rules%rowtype; nr clinic_prices.contract_price_rules%rowtype;
  done int := 0; same int := 0;
  grps constant text[] := array['consult', 'lab', 'radiology', 'clinics', 'emergency', 'dental', 'physio'];
begin
  if actor is null then raise exception 'no actor for the audit'; end if;
  if (select count(*) from clinic_prices.service_groups where code = any(grps) and scope = 'outpatient') <> 7 then raise exception 'service groups missing'; end if;
  for x in select * from (values
      ('نقابة التجاريين', 'نقابهالتجاريين', -50::numeric, -30::numeric, 'المالك 2026-11-29: الكشف − 50%، الباقي − 30% من سعر سونو'),
      ('ميد كارد', 'ميدكارد', -25, -25, 'المالك 2026-11-29: سعر سونو − 25% (نقدي + كاش باك 10%)'),
      ('ميدي كونسلت', 'ميديكونسلت', -30, -30, 'المالك 2026-11-29: سعر سونو − 30% (آجل)'),
      ('selektiv', 'selektiv', -20, -20, 'المالك 2026-11-29: سعر سونو − 20%')) v(name, key, consult_pct, other_pct, note)
  loop
    select count(*) into n from public.contracting_entities where regexp_replace(lower(translate(name, 'أإآةى', 'اااهي')), '\s+', '', 'g') = x.key;
    if n > 1 then raise exception 'more than one entity named «%» — stop', x.name; end if;
    if n = 0 then raise notice 'skip «%»: entity not on live', x.name; continue; end if;
    select k.id into kid from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id
     where regexp_replace(lower(translate(e.name, 'أإآةى', 'اااهي')), '\s+', '', 'g') = x.key and k.status in ('active', 'negotiating')
     order by (k.status = 'active') desc, k.start_date desc limit 1;
    if kid is null then raise notice 'skip «%»: no active / negotiating contract', x.name; continue; end if;
    foreach g in array grps loop
      pct := case when g = 'consult' then x.consult_pct else x.other_pct end;
      r := null;
      select * into r from clinic_prices.contract_price_rules where contract_id = kid and group_code = g;
      if r.id is not null and r.source = 'center' and r.adjust_percent = pct and r.rounding = 1 then same := same + 1; continue; end if;
      insert into clinic_prices.contract_price_rules(contract_id, group_code, source, source_list_id, fixed_price, adjust_percent, rounding, notes, created_by)
      values (kid, g, 'center', null, null, pct, 1, x.note, actor)
      on conflict (contract_id, group_code) do update set source = 'center', source_list_id = null, fixed_price = null,
        adjust_percent = excluded.adjust_percent, rounding = 1, notes = excluded.notes, updated_by = actor, updated_at = now()
      returning * into nr;
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'rule_import', kid,
        jsonb_build_object('migration', '20261130020000', 'entity', x.name, 'group_code', g,
          'old', case when r.id is null then null else to_jsonb(r) end, 'new', to_jsonb(nr)));
      done := done + 1;
    end loop;
  end loop;
  raise notice 'contract_rules_sono_discounts: % rule(s) written, % already identical', done, same;
end $$;
commit;
