-- Rollback of 20261128230000_contract_price_rules_ui: restores contract_price_rules_command exactly as 20261127330000 left it
-- and drops the helper / read functions added here. Rules and audit rows are untouched.
begin;
create or replace function public.contract_price_rules_command(p_action text, p_payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); k uuid := nullif(p_payload->>'contract_id', '')::uuid; r clinic_prices.contract_price_rules%rowtype;
        old jsonb; src text; lid uuid;
begin
  if me is null then raise exception 'سجّل الدخول الأول'; end if;
  if p_action in ('set_rule', 'delete_rule', 'set_admin_fee') then
    if not (public.can_manage_contracting_entities() or public.can_approve_contracts()) then raise exception 'تعديل قواعد تسعير العقود لمدير التعاقدات أو المدير المالي أو السوبر أدمن'; end if;
    if not exists (select 1 from public.contracting_entity_contracts where id = k) then raise exception 'العقد مش موجود'; end if;
  elsif p_action in ('map_category', 'map_service') then
    if not clinic_prices.manage() then raise exception 'ربط الأقسام بالمجموعات لمدير لوائح الأسعار'; end if;
  else raise exception 'إجراء غير معروف'; end if;

  if p_action = 'set_rule' then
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
drop function if exists public.contract_price_rules_preview(uuid, uuid);
drop function if exists public.contract_price_rules_contract(uuid);
drop function if exists clinic_prices.can_edit_contract_rules();
commit;
