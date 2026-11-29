-- Rule 9 as-role check of the «قواعد التسعير» screen on the LIVE state (20261127330000 + 20261128230000 applied). No -v body.
-- Ends in ROLLBACK: the temporary rule / admin fee / module grant below are never kept.
-- Run: psql -v ON_ERROR_STOP=1 -f tests/contract-price-rules-as-role-live-rollback.sql
-- Real accounts, picked by role: one active contract_manager, one active financial_manager (if any) and one active accountant.
-- If the accountant has no VIEW on contracting_entities, VIEW is granted inside this transaction (rolled back) — that is the
-- exact case the permission fix closes: VIEW opens the screen read-only, every write is refused.
begin;
create temp table cpr_role_results(step text, who text, expected text, actual text, ok boolean);
grant all on cpr_role_results to authenticated;
do $$
declare
  k uuid; svc uuid; cm record; fm record; acc record; r jsonb;
begin
  select c.id into k from public.contracting_entity_contracts c where c.status = 'active' order by c.start_date desc limit 1;
  if k is null then raise exception 'no active contract to test on'; end if;
  select id into svc from public.pricing_services where active order by name limit 1;
  select a.id, a.user_id, a.name into cm from public.admins a where a.active and a.user_id is not null and (a.role = 'contract_manager' or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = 'contract_manager')) order by (a.role = 'contract_manager') desc, a.name limit 1;
  select a.id, a.user_id, a.name into fm from public.admins a where a.active and a.user_id is not null and (a.role = 'financial_manager' or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = 'financial_manager')) order by (a.role = 'financial_manager') desc, a.name limit 1;
  select a.id, a.user_id, a.name into acc from public.admins a where a.active and a.user_id is not null and a.role = 'accountant'
    and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('contract_manager', 'general_manager', 'super_admin', 'financial_manager'))
    order by exists (select 1 from public.admin_module_permissions p where p.admin_id = a.id and p.module_key = 'contracting_entities' and p.can_view) desc, a.name limit 1;
  if acc.id is null then  -- no plain accountant: any real account whose roles (primary + extra) do not include an editing role
    select a.id, a.user_id, a.name into acc from public.admins a where a.active and a.user_id is not null
      and a.role not in ('contract_manager', 'general_manager', 'super_admin', 'financial_manager', 'ai_assistant')
      and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('contract_manager', 'general_manager', 'super_admin', 'financial_manager'))
      order by (a.role in ('accountant', 'cashier', 'treasurer')) desc, (a.role = 'reception') desc, a.name limit 1;
  end if;
  if cm.id is null then raise exception 'no active contract_manager account'; end if;
  insert into cpr_role_results values ('no-edit account used', (select role from public.admins where id = acc.id), 'its primary role', null, null);
  if acc.id is not null then
    insert into public.admin_module_permissions(admin_id, module_key, can_view) values (acc.id, 'contracting_entities', true)
      on conflict (admin_id, module_key) do update set can_view = true;
  end if;

  -- contract_manager: read, save rule, save fee, preview, delete rule → all succeed
  perform set_config('request.jwt.claims', jsonb_build_object('sub', cm.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cm.user_id::text, true);
  execute 'set local role authenticated';
  begin r := public.contract_price_rules_contract(k);
    insert into cpr_role_results values ('open screen', 'contract_manager', 'can_edit = true', r->>'can_edit', (r->>'can_edit')::boolean);
  exception when others then insert into cpr_role_results values ('open screen', 'contract_manager', 'ok', sqlerrm, false); end;
  begin r := public.contract_price_rules_command('set_rule', jsonb_build_object('contract_id', k, 'group_code', 'lab', 'source', 'center', 'adjust_percent', -10, 'rounding', 5));
    insert into cpr_role_results values ('حفظ (rule)', 'contract_manager', 'saved lab −10%', r->>'adjust_percent', (r->>'adjust_percent')::numeric = -10);
  exception when others then insert into cpr_role_results values ('حفظ (rule)', 'contract_manager', 'saved', sqlerrm, false); end;
  begin r := public.contract_price_rules_command('set_admin_fee', jsonb_build_object('contract_id', k, 'admin_fee_percent', 5));
    insert into cpr_role_results values ('حفظ المصاريف', 'contract_manager', '5', r->>'admin_fee_percent', (r->>'admin_fee_percent')::numeric = 5);
  exception when others then insert into cpr_role_results values ('حفظ المصاريف', 'contract_manager', 'saved', sqlerrm, false); end;
  begin r := public.contract_price_rules_preview(k, svc);
    insert into cpr_role_results values ('احسب', 'contract_manager', 'answers (price or reason)', coalesce(r->'result'->>'price', r->>'message'), r ? 'ok');
  exception when others then insert into cpr_role_results values ('احسب', 'contract_manager', 'answers', sqlerrm, false); end;
  begin r := public.contract_price_rules_command('delete_rule', jsonb_build_object('contract_id', k, 'group_code', 'lab'));
    insert into cpr_role_results values ('شيل القاعدة', 'contract_manager', 'deleted', r->>'deleted', r ? 'deleted');
  exception when others then insert into cpr_role_results values ('شيل القاعدة', 'contract_manager', 'deleted', sqlerrm, false); end;
  execute 'reset role';

  -- financial_manager: save rule succeeds
  if fm.id is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', fm.user_id::text, true);
    execute 'set local role authenticated';
    begin r := public.contract_price_rules_command('set_rule', jsonb_build_object('contract_id', k, 'group_code', 'radiology', 'source', 'center', 'adjust_percent', -20, 'rounding', 5));
      insert into cpr_role_results values ('حفظ (rule)', 'financial_manager', 'saved', r->>'group_code', r->>'group_code' = 'radiology');
    exception when others then insert into cpr_role_results values ('حفظ (rule)', 'financial_manager', 'saved', sqlerrm, false); end;
    execute 'reset role';
  end if;

  -- accountant with VIEW: opens read-only, every write refused
  if acc.id is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', acc.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', acc.user_id::text, true);
    execute 'set local role authenticated';
    begin r := public.contract_price_rules_contract(k);
      insert into cpr_role_results values ('open screen', 'no-edit role', 'read-only: can_edit = false', r->>'can_edit', not (r->>'can_edit')::boolean);
    exception when others then insert into cpr_role_results values ('open screen', 'no-edit role', 'read-only or refused', sqlerrm, sqlerrm = 'غير مسموح'); end;
    begin perform public.contract_price_rules_command('set_rule', jsonb_build_object('contract_id', k, 'group_code', 'lab', 'source', 'center', 'adjust_percent', -99));
      insert into cpr_role_results values ('حفظ (rule)', 'no-edit role', 'refused', 'SAVED', false);
    exception when others then insert into cpr_role_results values ('حفظ (rule)', 'no-edit role', 'refused', sqlerrm, sqlerrm like 'تعديل قواعد تسعير العقود%'); end;
    begin perform public.contract_price_rules_command('set_admin_fee', jsonb_build_object('contract_id', k, 'admin_fee_percent', 50));
      insert into cpr_role_results values ('حفظ المصاريف', 'no-edit role', 'refused', 'SAVED', false);
    exception when others then insert into cpr_role_results values ('حفظ المصاريف', 'no-edit role', 'refused', sqlerrm, sqlerrm like 'تعديل قواعد تسعير العقود%'); end;
    execute 'reset role';
  else
    insert into cpr_role_results values ('no-edit role', '—', 'an active account without an editing role', 'none found', false);
  end if;
end $$;
select step, who, expected, actual, ok from cpr_role_results;
-- account names are not printed (only roles); the picked ids stay inside this rolled-back transaction
select 'all ok' part, bool_and(ok) from cpr_role_results where ok is not null;
rollback;
