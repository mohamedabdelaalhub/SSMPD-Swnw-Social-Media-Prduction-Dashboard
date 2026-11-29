-- Contract price rules — management screen support + permission fix (follow-up to 20261127330000, already applied).
--  1. clinic_prices.can_edit_contract_rules(): contract_manager / general_manager / super_admin / financial_manager only.
--     20261127330000 used public.can_manage_contracting_entities(), which for controlled-finance accounts means «has VIEW on
--     contracting_entities» — so an accountant with view could change contract prices. That is closed here.
--  2. contract_price_rules_command: same body, new permission check, plus friendly validation (outpatient group only, source,
--     percent −100…1000, rounding > 0, admin fee 0…100) before the table constraints fire.
--  3. contract_price_rules_workspace(): adds the source lists (active/draft, not deleted), the caller's can_edit / can_map flags,
--     and for one contract (optional p_contract) its rules, admin fee and a preview of up to 5 priced services per group.
--  4. contract_price_rules_preview(contract, service): what resolve() would give today for one service — read only.
-- No prices change. Rollback: supabase/rollbacks/20261128230000_contract_price_rules_ui.rollback.sql
begin;

create or replace function clinic_prices.can_edit_contract_rules() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('contract_manager') or public.has_role('general_manager')
    or public.has_role('super_admin') or public.has_role('financial_manager'))
$$;
revoke all on function clinic_prices.can_edit_contract_rules() from public, anon;
grant execute on function clinic_prices.can_edit_contract_rules() to authenticated;

create or replace function public.contract_price_rules_command(p_action text, p_payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); k uuid := nullif(p_payload->>'contract_id', '')::uuid; r clinic_prices.contract_price_rules%rowtype;
        old jsonb; src text; lid uuid;
begin
  if me is null then raise exception 'سجّل الدخول الأول'; end if;
  if p_action in ('set_rule', 'delete_rule', 'set_admin_fee') then
    if not clinic_prices.can_edit_contract_rules() then raise exception 'تعديل قواعد تسعير العقود لمسؤول التعاقدات أو المدير العام أو المدير المالي أو السوبر أدمن'; end if;
    if not exists (select 1 from public.contracting_entity_contracts where id = k) then raise exception 'العقد مش موجود'; end if;
  elsif p_action in ('map_category', 'map_service') then
    if not clinic_prices.manage() then raise exception 'ربط الأقسام بالمجموعات لمدير لوائح الأسعار'; end if;
  else raise exception 'إجراء غير معروف'; end if;

  if p_action = 'set_rule' then
    if not exists (select 1 from clinic_prices.service_groups where code = p_payload->>'group_code' and scope = 'outpatient') then raise exception 'اختار مجموعة خدمات (العيادات الخارجية بس دلوقتي)'; end if;
    if coalesce(p_payload->>'source', '') not in ('center', 'list') then raise exception 'اختار مصدر السعر'; end if;
    if coalesce(nullif(p_payload->>'adjust_percent', '')::numeric, 0) not between -100 and 1000 then raise exception 'النسبة لازم تبقى بين -100 و 1000'; end if;
    if coalesce(nullif(p_payload->>'rounding', '')::numeric, 0.01) <= 0 then raise exception 'التقريب لازم يبقى أكبر من صفر'; end if;
    src := p_payload->>'source'; lid := nullif(p_payload->>'source_list_id', '')::uuid;
    if src = 'list' and not exists (select 1 from clinic_prices.lists where id = lid and deleted_at is null and status in ('active', 'draft')) then raise exception 'اختار لايحة مصدر موجودة'; end if;
    select * into r from clinic_prices.contract_price_rules where contract_id = k and group_code = p_payload->>'group_code';
    old := to_jsonb(r);
    insert into clinic_prices.contract_price_rules(contract_id, group_code, source, source_list_id, adjust_percent, rounding, notes, created_by)
    values (k, p_payload->>'group_code', src, case when src = 'list' then lid end, coalesce((p_payload->>'adjust_percent')::numeric, 0),
            coalesce(nullif(p_payload->>'rounding', '')::numeric, 0.01), coalesce(p_payload->>'notes', ''), me)
    on conflict (contract_id, group_code) do update set source = excluded.source, source_list_id = excluded.source_list_id,
      adjust_percent = excluded.adjust_percent, rounding = excluded.rounding, notes = excluded.notes, updated_by = me, updated_at = now()
    returning * into r;
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (me, 'set_rule', k, jsonb_build_object('old', old, 'new', to_jsonb(r)));
    return to_jsonb(r);
  elsif p_action = 'delete_rule' then
    delete from clinic_prices.contract_price_rules where contract_id = k and group_code = p_payload->>'group_code' returning * into r;
    if r.id is null then raise exception 'مفيش قاعدة للمجموعة دي'; end if;
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (me, 'delete_rule', k, jsonb_build_object('old', to_jsonb(r)));
    return jsonb_build_object('deleted', r.id);
  elsif p_action = 'set_admin_fee' then
    if coalesce(nullif(p_payload->>'admin_fee_percent', '')::numeric, -1) not between 0 and 100 then raise exception 'المصاريف الإدارية لازم تبقى نسبة من 0 لـ 100'; end if;
    select jsonb_build_object('admin_fee_percent', admin_fee_percent) into old from public.contracting_entity_contracts where id = k;
    update public.contracting_entity_contracts set admin_fee_percent = (p_payload->>'admin_fee_percent')::numeric, updated_at = now() where id = k;
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (me, 'set_admin_fee', k, jsonb_build_object('old', old, 'new', p_payload->'admin_fee_percent'));
    return jsonb_build_object('admin_fee_percent', (p_payload->>'admin_fee_percent')::numeric);
  elsif p_action = 'map_category' then
    insert into clinic_prices.service_group_categories(category, group_code) values (p_payload->>'category', p_payload->>'group_code')
    on conflict (category) do update set group_code = excluded.group_code;
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (me, 'map_category', null, p_payload);
    return p_payload;
  else
    insert into clinic_prices.service_group_services(service_id, group_code) values ((p_payload->>'service_id')::uuid, p_payload->>'group_code')
    on conflict (service_id) do update set group_code = excluded.group_code;
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details) values (me, 'map_service', null, p_payload);
    return p_payload;
  end if;
end $$;
revoke all on function public.contract_price_rules_command(text, jsonb) from public, anon;
grant execute on function public.contract_price_rules_command(text, jsonb) to authenticated;

create or replace function public.contract_price_rules_contract(p_contract uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare k record;
begin
  if not (public.can_manage_contracting_entities() or public.can_approve_contracts() or clinic_prices.manage()) then raise exception 'غير مسموح'; end if;
  select c.id, c.admin_fee_percent, c.start_date, c.end_date, c.status, e.name entity_name into k
    from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id where c.id = p_contract;
  if k.id is null then raise exception 'العقد مش موجود'; end if;
  return jsonb_build_object(
    'contract', to_jsonb(k),
    'can_edit', clinic_prices.can_edit_contract_rules(),
    'can_map', clinic_prices.manage(),
    'groups', (select coalesce(jsonb_agg(jsonb_build_object('code', g.code, 'name_ar', g.name_ar,
                 'services', (select count(*) from public.pricing_services s where s.active and clinic_prices.service_group(s.id) = g.code)) order by g.sort), '[]')
               from clinic_prices.service_groups g where g.scope = 'outpatient'),
    'lists', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'version', l.version, 'status', l.status, 'kind', l.list_kind, 'year', l.issue_year) order by l.name, l.version desc), '[]')
              from clinic_prices.lists l where l.deleted_at is null and l.status in ('active', 'draft') and l.contract_id is null),
    'rules', (select coalesce(jsonb_agg(to_jsonb(r)), '[]') from clinic_prices.contract_price_rules r where r.contract_id = p_contract),
    'unmapped_services', (select count(*) from public.pricing_services s where s.active and clinic_prices.service_group(s.id) is null));
end $$;
revoke all on function public.contract_price_rules_contract(uuid) from public, anon;
grant execute on function public.contract_price_rules_contract(uuid) to authenticated;

create or replace function public.contract_price_rules_preview(p_contract uuid, p_service uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s record; r jsonb;
begin
  if not (public.can_manage_contracting_entities() or public.can_approve_contracts() or clinic_prices.manage()) then raise exception 'غير مسموح'; end if;
  select id, name, base_price into s from public.pricing_services where id = p_service;
  if s.id is null then raise exception 'الخدمة مش موجودة'; end if;
  begin
    r := clinic_prices.resolve(s.id, s.base_price, current_date, p_contract);
    return jsonb_build_object('ok', true, 'service', s.name, 'group', clinic_prices.service_group(s.id), 'result', r);
  exception when others then
    return jsonb_build_object('ok', false, 'service', s.name, 'group', clinic_prices.service_group(s.id), 'message', sqlerrm);
  end;
end $$;
revoke all on function public.contract_price_rules_preview(uuid, uuid) from public, anon;
grant execute on function public.contract_price_rules_preview(uuid, uuid) to authenticated;

commit;
