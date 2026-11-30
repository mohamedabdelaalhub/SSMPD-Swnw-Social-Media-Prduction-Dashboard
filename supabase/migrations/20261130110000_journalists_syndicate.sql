-- «نقابة الصحفيين» (owner 2026-11-30, relayed by main 7: «نقابة الصحفيين تاخد لايحة سونو بخصم 30% — تعامل كاش»).
--   1. The entity «نقابة الصحفيين» (category unions), created if missing.
--   2. Its contract, created «negotiating» if it has none (activation stays with the financial manager / super admin), cash:
--      booking_billing_kind 'discount' (the patient pays the discounted price). Start date = the apply date, a placeholder flagged
--      in terms_notes until the agreement date is known.
--   3. Seven outpatient group rules = «لائحة أسعار سونو 2026 — مرجع التعاقدات» − 30 %, rounding 1 EGP (same shape as التجاريين in
--      20261130020000). The consultation is −30 % like the rest until the owner says otherwise (التجاريين has −50 % on it).
-- Needs 20261130020000 (the Sono 2026 reference list). Prices change only after the contract is activated.
-- Audit: clinic_prices.rule_audit (action 'entity_setup' / 'rule_import', details.migration '20261130110000'). Idempotent.
-- Rollback: supabase/rollbacks/20261130110000_journalists_syndicate.rollback.sql
begin;
do $$
declare
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  lid uuid; eid uuid; kid uuid; n int; g text; r clinic_prices.contract_price_rules%rowtype; nr clinic_prices.contract_price_rules%rowtype; done int := 0;
  grps constant text[] := array['consult', 'lab', 'radiology', 'clinics', 'emergency', 'dental', 'physio'];
  note constant text := 'المالك 2026-11-30: لايحة سونو 2026 − 30% (كاش)';
begin
  if actor is null then raise exception 'no actor for the audit'; end if;
  select count(*) into n from clinic_prices.lists where name = 'لائحة أسعار سونو 2026 — مرجع التعاقدات' and deleted_at is null and status = 'active';
  if n <> 1 then raise exception 'the Sono 2026 reference list (20261130020000) must exist and be active — found %', n; end if;
  select id into lid from clinic_prices.lists where name = 'لائحة أسعار سونو 2026 — مرجع التعاقدات' and deleted_at is null and status = 'active';

  select count(*) into n from public.contracting_entities where regexp_replace(translate(name, 'أإآةى', 'اااهي'), '\s+', '', 'g') = 'نقابهالصحفيين';
  if n > 1 then raise exception 'more than one «نقابة الصحفيين» — stop'; end if;
  select id into eid from public.contracting_entities where regexp_replace(translate(name, 'أإآةى', 'اااهي'), '\s+', '', 'g') = 'نقابهالصحفيين';
  if eid is null then
    insert into public.contracting_entities(name, entity_type, category, created_by) values ('نقابة الصحفيين', 'other', 'unions', actor) returning id into eid;
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'entity_setup', null,
      jsonb_build_object('migration', '20261130110000', 'step', 'entity_created', 'entity_id', eid, 'name', 'نقابة الصحفيين'));
  end if;

  select k.id into kid from public.contracting_entity_contracts k where k.entity_id = eid and k.status in ('active', 'negotiating')
   order by (k.status = 'active') desc, k.start_date desc limit 1;
  if kid is null then
    insert into public.contracting_entity_contracts(entity_id, start_date, end_date, status, cashback_percent, booking_billing_kind, terms_notes, created_by)
    values (eid, current_date, null, 'negotiating', 0, 'discount', 'كاش — لايحة سونو 2026 − 30%. تاريخ البداية مؤقت (يوم التطبيق) — محتاج تأكيد قبل التفعيل (المالك 2026-11-30)', actor)
    returning id into kid;
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'entity_setup', kid,
      jsonb_build_object('migration', '20261130110000', 'step', 'contract_created', 'entity_id', eid));
  end if;

  foreach g in array grps loop
    r := null;
    select * into r from clinic_prices.contract_price_rules where contract_id = kid and group_code = g;
    if r.id is not null and r.source = 'list' and r.source_list_id = lid and r.adjust_percent = -30 and r.rounding = 1 then continue; end if;
    insert into clinic_prices.contract_price_rules(contract_id, group_code, source, source_list_id, fixed_price, adjust_percent, rounding, notes, created_by)
    values (kid, g, 'list', lid, null, -30, 1, note, actor)
    on conflict (contract_id, group_code) do update set source = 'list', source_list_id = excluded.source_list_id, fixed_price = null,
      adjust_percent = -30, rounding = 1, notes = excluded.notes, updated_by = actor, updated_at = now()
    returning * into nr;
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (actor, 'rule_import', kid,
      jsonb_build_object('migration', '20261130110000', 'step', 'rule', 'entity', 'نقابة الصحفيين', 'group_code', g,
        'old', case when r.id is null then null else to_jsonb(r) end, 'new', to_jsonb(nr)));
    done := done + 1;
  end loop;
  raise notice 'journalists_syndicate: entity %, contract %, % rule(s) written', eid, kid, done;
end $$;
commit;
