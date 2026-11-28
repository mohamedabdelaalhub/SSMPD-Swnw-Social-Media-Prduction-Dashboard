-- Contract price rules — management screen support + permission fix (follow-up to 20261127330000, already applied).
--  1. clinic_prices.can_edit_contract_rules(): contract_manager / general_manager / super_admin / financial_manager only.
--     20261127330000 used public.can_manage_contracting_entities(), which for controlled-finance accounts means «has VIEW on
--     contracting_entities» — so an accountant with view could change contract prices. That is closed here.
--  2. contract_price_rules_command: same body, new permission check, plus friendly validation (outpatient group only, source,
--     percent −100…1000, rounding > 0, admin fee 0…100) before the table constraints fire.
--  3. contract_price_rules_workspace(): adds the source lists (active/draft, not deleted), the caller's can_edit / can_map flags,
--     and for one contract (optional p_contract) its rules, admin fee and a preview of up to 5 priced services per group.
--  4. contract_price_rules_preview(contract, service): what resolve() would give today for one service — read only.
--  5. Rule source 'fixed' (Mahmoud/Dina 2026-11-28: e.g. Mednet consult 300 flat): contract_price_rules.fixed_price, one price
--     for every service of the group; percent and rounding are not applied to it. resolve_contract_rules() learns it.
-- No prices change. Rollback: supabase/rollbacks/20261128230000_contract_price_rules_ui.rollback.sql
begin;

alter table clinic_prices.contract_price_rules add column if not exists fixed_price numeric(14,2);
do $$ declare c record; begin
  for c in select conname from pg_constraint where conrelid = 'clinic_prices.contract_price_rules'::regclass and contype = 'c'
            and pg_get_constraintdef(oid) like '%''center''%' and pg_get_constraintdef(oid) not like '%''fixed''%' loop
    execute format('alter table clinic_prices.contract_price_rules drop constraint %I', c.conname);
  end loop;
  if not exists (select 1 from pg_constraint where conrelid = 'clinic_prices.contract_price_rules'::regclass and conname = 'contract_price_rules_source_kind') then
    alter table clinic_prices.contract_price_rules add constraint contract_price_rules_source_kind check (source in ('center', 'list', 'fixed'));
    alter table clinic_prices.contract_price_rules add constraint contract_price_rules_fixed_price check ((source = 'fixed') = (fixed_price is not null and fixed_price > 0));
  end if;
end $$;

create or replace function clinic_prices.resolve_contract_rules(p_service uuid, p_base numeric, p_date date, p_contract uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c public.contracting_entity_contracts%rowtype; g text; r clinic_prices.contract_price_rules%rowtype; src numeric; val numeric;
        q jsonb; t jsonb; coverage numeric := 0; why text;
begin
  if p_contract is null or not exists (select 1 from clinic_prices.contract_price_rules where contract_id = p_contract) then return null; end if;
  select * into c from public.contracting_entity_contracts where id = p_contract and status = 'active' and p_date between start_date and coalesce(end_date, '9999-12-31');
  if not found then raise exception 'عقد الجهة غير ساري في تاريخ الخدمة'; end if;
  select x into t from jsonb_array_elements(c.price_list_terms) x where x->>'service_id' = p_service::text;
  if coalesce((t->>'excluded')::boolean, false) then raise exception 'الخدمة مستثناة من عقد الجهة'; end if;
  -- a) exception: fixed item on the contract's own linked list
  if c.price_list_id is not null and c.price_list_link_status = 'active'
     and exists (select 1 from clinic_prices.items i where i.list_id = c.price_list_id and i.service_id = p_service) then
    q := clinic_prices.resolve_explicit_list(p_service, p_base, p_date, c.price_list_id) || jsonb_build_object('rule', 'exception');
  else
    -- b) group rule
    g := clinic_prices.service_group(p_service);
    select * into r from clinic_prices.contract_price_rules where contract_id = p_contract and group_code = g;
    if r.id is null then raise exception 'الخدمة مش في عقد الجهة — الاستقبال هيأكد'; end if;
    if r.source = 'fixed' then
      src := r.fixed_price; why := 'سعر ثابت للمجموعة في العقد';
    elsif r.source = 'center' then
      src := (clinic_prices.resolve_before_offer(p_service, p_base, p_date, null)->>'price')::numeric;
      why := 'سعر سونو';
    else
      select i.fixed_price into src from clinic_prices.items i join clinic_prices.lists l on l.id = i.list_id
       where i.list_id = r.source_list_id and i.service_id = p_service and l.status = 'active' and l.deleted_at is null and i.fixed_price > 0;
      if src is null then raise exception 'الخدمة مالهاش سعر في لايحة المصدر لعقد الجهة — الاستقبال هيأكد'; end if;
      select name into why from clinic_prices.lists where id = r.source_list_id;
    end if;
    val := case when r.source = 'fixed' then src else round(src * (1 + r.adjust_percent / 100) / r.rounding) * r.rounding end;
    if val <= 0 then raise exception 'التسعير يجعل السعر صفرًا أو سالبًا'; end if;
    q := jsonb_build_object('price', round(val, 2), 'source', 'contract_rule', 'rule', r.group_code, 'source_price', src,
      'adjust_percent', r.adjust_percent, 'source_list_id', r.source_list_id,
      'reason', why || case when r.adjust_percent = 0 then '' when r.adjust_percent > 0 then ' + ' || trim(to_char(r.adjust_percent, 'FM990.###')) || '%' else ' − ' || trim(to_char(-r.adjust_percent, 'FM990.###')) || '%' end);
  end if;
  if c.booking_billing_kind = 'insurer' then coverage := coalesce((t->>'coverage_percent')::numeric, c.booking_coverage, 0); end if;
  return q || jsonb_build_object('contract_id', c.id, 'contract_terms', coalesce(t, '{}'), 'coverage', coverage,
    'requires_authorization', coalesce((t->>'requires_authorization')::boolean, false), 'admin_fee_percent', c.admin_fee_percent);
end $$;
revoke all on function clinic_prices.resolve_contract_rules(uuid, numeric, date, uuid) from public, anon, authenticated;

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
    if coalesce(p_payload->>'source', '') not in ('center', 'list', 'fixed') then raise exception 'اختار مصدر السعر'; end if;
    if p_payload->>'source' = 'fixed' and coalesce(nullif(p_payload->>'fixed_price', '')::numeric, 0) <= 0 then raise exception 'اكتب السعر الثابت للمجموعة'; end if;
    if coalesce(nullif(p_payload->>'adjust_percent', '')::numeric, 0) not between -100 and 1000 then raise exception 'النسبة لازم تبقى بين -100 و 1000'; end if;
    if coalesce(nullif(p_payload->>'rounding', '')::numeric, 0.01) <= 0 then raise exception 'التقريب لازم يبقى أكبر من صفر'; end if;
    src := p_payload->>'source'; lid := nullif(p_payload->>'source_list_id', '')::uuid;
    if src = 'list' and not exists (select 1 from clinic_prices.lists where id = lid and deleted_at is null and status in ('active', 'draft')) then raise exception 'اختار لايحة مصدر موجودة'; end if;
    select * into r from clinic_prices.contract_price_rules where contract_id = k and group_code = p_payload->>'group_code';
    old := to_jsonb(r);
    insert into clinic_prices.contract_price_rules(contract_id, group_code, source, source_list_id, fixed_price, adjust_percent, rounding, notes, created_by)
    values (k, p_payload->>'group_code', src, case when src = 'list' then lid end, case when src = 'fixed' then (p_payload->>'fixed_price')::numeric end,
            case when src = 'fixed' then 0 else coalesce((p_payload->>'adjust_percent')::numeric, 0) end,
            coalesce(nullif(p_payload->>'rounding', '')::numeric, 0.01), coalesce(p_payload->>'notes', ''), me)
    on conflict (contract_id, group_code) do update set source = excluded.source, source_list_id = excluded.source_list_id, fixed_price = excluded.fixed_price,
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
