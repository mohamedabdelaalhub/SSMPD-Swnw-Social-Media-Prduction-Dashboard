-- Contracting entities for the contract-pricing import (owner 2026-11-29, relayed by main chat 7):
--   1. «نقابة الاطباء» → renamed «مشروع علاج نقابة الأطباء» (one entity; the yearly syndicate lists 2023–2026 stay as reference lists).
--      Its latest contract gets the sheet's terms: 2026-06-16 → 2027-06-15, deferred (booking_billing_kind 'insurer').
--   2. «ميد كارد» (new if missing, category insurance): contract 2026-07-15 → 2027-07-14, cash (booking_billing_kind 'discount' —
--      the patient pays the discounted price), cashback 10 %. The −25 % group rules come from the contracts dry run.
--   3. «ميدي كونسلت» (new if missing, category insurance): deferred (booking_billing_kind 'insurer'). Its contract dates are NOT in the
--      sheet: start = 2026-11-30 as a placeholder, flagged in terms_notes — confirm before activation.
-- New contracts are created «negotiating» (never active): activation stays with the financial manager / super admin («تفعيل العقد»).
-- Every change is recorded in clinic_prices.rule_audit (action 'entity_setup', details.migration '20261130010000') with the row before,
-- so the rollback restores exactly. Idempotent: a second run finds everything in place and changes nothing.
-- Rollback: supabase/rollbacks/20261130010000_contract_entities_setup.rollback.sql
begin;
do $$
declare
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  e record; k record; eid uuid; kid uuid; n int; done int := 0;
  fold constant text := 'أإآةى';
begin
  if actor is null then raise exception 'no actor for the audit'; end if;

  -- 1. the doctors' syndicate entity
  select count(*) into n from public.contracting_entities
   where regexp_replace(translate(name, 'أإآةى', 'اااهي'), '\s+', ' ', 'g') in ('نقابه الاطباء', 'مشروع علاج نقابه الاطباء');
  if n <> 1 then raise exception 'expected exactly one «نقابة الاطباء» / «مشروع علاج نقابة الأطباء» entity, found %', n; end if;
  select * into e from public.contracting_entities
   where regexp_replace(translate(name, 'أإآةى', 'اااهي'), '\s+', ' ', 'g') in ('نقابه الاطباء', 'مشروع علاج نقابه الاطباء');
  if e.name <> 'مشروع علاج نقابة الأطباء' then
    update public.contracting_entities set name = 'مشروع علاج نقابة الأطباء', updated_at = now() where id = e.id;
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'entity_setup', null,
      jsonb_build_object('migration', '20261130010000', 'step', 'rename', 'entity_id', e.id, 'old_name', e.name, 'new_name', 'مشروع علاج نقابة الأطباء'));
    done := done + 1;
  end if;
  select * into k from public.contracting_entity_contracts where entity_id = e.id order by (status = 'active') desc, start_date desc limit 1;
  if k.id is null then raise notice 'syndicate: no contract yet — terms not set (create it from the contracts screen)';
  elsif k.start_date is distinct from date '2026-06-16' or k.end_date is distinct from date '2027-06-15' or k.booking_billing_kind is distinct from 'insurer' then
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'entity_setup', k.id,
      jsonb_build_object('migration', '20261130010000', 'step', 'contract_terms', 'old', jsonb_build_object('start_date', k.start_date, 'end_date', k.end_date, 'booking_billing_kind', k.booking_billing_kind)));
    update public.contracting_entity_contracts set start_date = date '2026-06-16', end_date = date '2027-06-15', booking_billing_kind = 'insurer', updated_at = now() where id = k.id;
    done := done + 1;
  end if;

  -- 2 + 3. ميد كارد / ميدي كونسلت
  for e in select * from (values
      ('ميد كارد', 'ميدكارد', date '2026-07-15', date '2027-07-14', 'discount', 10::numeric, 'نقدي — كاش باك 10% (المالك 2026-11-29)'),
      ('ميدي كونسلت', 'ميديكونسلت', date '2026-11-30', null::date, 'insurer', 0::numeric, 'آجل. تاريخ البداية مؤقت — محتاج تأكيد قبل التفعيل (المالك 2026-11-29)')) v(name, key, s, en, kind, cb, note)
  loop
    select count(*) into n from public.contracting_entities where regexp_replace(translate(name, 'أإآةى', 'اااهي'), '\s+', '', 'g') = e.key;
    if n > 1 then raise exception 'more than one entity named «%» — stop', e.name; end if;
    select id into eid from public.contracting_entities where regexp_replace(translate(name, 'أإآةى', 'اااهي'), '\s+', '', 'g') = e.key;
    if eid is null then
      insert into public.contracting_entities(name, entity_type, category, created_by) values (e.name, 'other', 'insurance', actor) returning id into eid;
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'entity_setup', null,
        jsonb_build_object('migration', '20261130010000', 'step', 'entity_created', 'entity_id', eid, 'name', e.name));
      done := done + 1;
    end if;
    select * into k from public.contracting_entity_contracts where entity_id = eid order by (status = 'active') desc, start_date desc limit 1;
    if k.id is null then
      insert into public.contracting_entity_contracts(entity_id, start_date, end_date, status, cashback_percent, booking_billing_kind, terms_notes, created_by)
        values (eid, e.s, e.en, 'negotiating', e.cb, e.kind, e.note, actor) returning id into kid;
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'entity_setup', kid,
        jsonb_build_object('migration', '20261130010000', 'step', 'contract_created', 'entity_id', eid));
      done := done + 1;
    elsif k.cashback_percent is distinct from e.cb or k.booking_billing_kind is distinct from e.kind
          or (e.name = 'ميد كارد' and (k.start_date is distinct from e.s or k.end_date is distinct from e.en)) then
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'entity_setup', k.id,
        jsonb_build_object('migration', '20261130010000', 'step', 'contract_terms', 'old', jsonb_build_object('start_date', k.start_date, 'end_date', k.end_date,
          'booking_billing_kind', k.booking_billing_kind, 'cashback_percent', k.cashback_percent)));
      update public.contracting_entity_contracts set cashback_percent = e.cb, booking_billing_kind = e.kind,
        start_date = case when e.name = 'ميد كارد' then e.s else start_date end, end_date = case when e.name = 'ميد كارد' then e.en else end_date end,
        updated_at = now() where id = k.id;
      done := done + 1;
    end if;
  end loop;
  raise notice 'contract_entities_setup: % change(s)', done;
end $$;
commit;
