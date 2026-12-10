-- APPLY (COMMIT) — DO NOT RUN without the owner's words in the main chat. Same steps as 20261210_sono_register_samar_dryrun.sql;
-- refuses unless ssmpd.owner_confirmed = 'yes' is set below, and raises (rolling everything back) unless every row passes.
begin;
set local lock_timeout = '5s';
-- select set_config('ssmpd.owner_confirmed', 'yes', true);   -- uncomment only after the owner's words
do $g$ begin if coalesce(current_setting('ssmpd.owner_confirmed', true), '') <> 'yes' then raise exception 'محتاج كلمة المالك — ssmpd.owner_confirmed'; end if; end $g$;
create temp table so(n serial, step text, ok boolean, detail text) on commit drop;
do $sm$
declare
  sono uuid := '00000000-0000-4000-8000-000000000002';
  main_reg uuid := '055cee1f-8fc5-4ed9-a20b-5b94849355a3';
  emp uuid := 'd280f4db-7e76-4f3e-b374-fb6ee87fde8e';
  sib text := '0102010203';  -- the newest treasury account; «خزينة سمر» gets the next code under the same parent
  own_admin uuid; own_uid uuid; n int; v_parent text; acc jsonb; v_code text; reg jsonb; rid uuid;
  regs_before text; accs_before text; regs_after text; accs_after text;
begin
  -- all reads as the script owner, before any role switch
  if exists (select 1 from clinic_finance.registers where name = 'خزينة سمر') then
    insert into so(step, ok, detail) values ('0 «خزينة سمر» already exists — nothing to do', true, (select id::text from clinic_finance.registers where name = 'خزينة سمر'));
    return;
  end if;
  if not exists (select 1 from clinic_finance.registers where id = main_reg and name = 'الخزينة الرئيسية' and treasury_kind = 'main' and branch_id = sono) then
    raise exception 'Sono main register 055cee1f not as expected'; end if;
  if not exists (select 1 from public.admins where id = emp and role = 'reception' and active and user_id is not null) then
    raise exception 'employee d280f4db is not an active reception account with a login'; end if;
  if exists (select 1 from clinic_finance.registers where assigned_to = emp) then raise exception 'the employee already has a register'; end if;
  select c.parent_code into v_parent from clinic_finance.account_config c where c.code = sib;
  if v_parent is null then raise exception 'parent of % not found', sib; end if;
  select count(*), min(xo.admin_id::text)::uuid into n, own_admin from clinic_finance.owner_override xo join public.admins a on a.id = xo.admin_id
   where xo.scope = 'contracts' and a.active and a.user_id is not null;
  if n <> 1 then raise exception 'owner account: % rows (expected 1)', n; end if;
  select user_id into own_uid from public.admins where id = own_admin;
  select md5(string_agg(to_jsonb(r)::text, '|' order by r.id)) into regs_before from clinic_finance.registers r;
  select md5(string_agg(c.code || ':' || to_jsonb(c)::text, '|' order by c.code)) into accs_before from clinic_finance.account_config c;
  insert into so(step, ok, detail) values ('0 found: Sono main 055cee1f, employee d280f4db (reception), parent account ' || v_parent || ', owner ' || left(own_admin::text, 8), true, null);

  -- 1) the chart account, as the owner, through «إضافة حساب فرعي» (clinic_finance_ledger_command 'account_child', auto code)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', own_uid::text, true);
  execute 'set local role authenticated';
  acc := public.clinic_finance_ledger_command('account_child', jsonb_build_object('parent_code', v_parent, 'name', 'خزينة سمر — تحصيل', 'kind', 'asset',
           'is_postable', true, 'auto_code', true, 'active', true), gen_random_uuid());
  execute 'reset role';
  v_code := acc->>'code';
  insert into so(step, ok, detail) select '1 chart account «خزينة سمر — تحصيل» under ' || v_parent,
    v_code is not null and (acc->>'group_code') is null and exists (select 1 from clinic_finance.accounts a where a.code = v_code and a.kind = 'asset')
    and exists (select 1 from clinic_finance.account_config c where c.code = v_code and c.parent_code = v_parent and c.active), 'code ' || coalesce(v_code, 'none');

  -- 2) the register, as the owner, through «إضافة خزينة» (clinic_finance_treasury_command 'register_save')
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', own_uid::text, true);
  execute 'set local role authenticated';
  reg := public.clinic_finance_treasury_command('register_save', jsonb_build_object('id', null, 'name', 'خزينة سمر', 'treasury_kind', 'collection',
           'account_code', v_code, 'notes', 'خزينة تحصيل فرعية. تسليم النقد للرئيسية عند انتهاء الوردية.', 'assigned_to', emp,
           'parent_register_id', main_reg, 'limit', 0), gen_random_uuid());
  -- 3) the shift-expense limits as the other reception registers (1000 / 1000)
  rid := (reg->>'id')::uuid;  -- register_save returns the saved row (no table read under the signed-in role)
  if rid is null then raise exception 'register_save returned no id: %', reg; end if;
  perform public.clinic_finance_shift_expense('set_limits', jsonb_build_object('register_id', rid, 'allowance', 1000, 'max', 1000));
  execute 'reset role';

  insert into so(step, ok, detail) select '2 register «خزينة سمر»', r.treasury_kind = 'collection' and r.operation_mode = 'receive' and r.branch_id = sono
      and r.account_code = v_code and r.assigned_to = emp and r.parent_register_id = main_reg and r.petty_limit = 0 and r.responsible_role is null
      and r.created_by = own_admin, jsonb_build_object('id', r.id, 'kind', r.treasury_kind, 'mode', r.operation_mode, 'branch', r.branch_id, 'account', r.account_code,
      'parent', r.parent_register_id, 'petty', r.petty_limit, 'created_by', left(r.created_by::text, 8))::text
    from clinic_finance.registers r where r.name = 'خزينة سمر';
  insert into so(step, ok, detail) select '3 shift-expense limits 1000 / 1000 like the other reception registers',
    r.shift_expense_allowance = 1000 and r.shift_expense_max = 1000, r.shift_expense_allowance || ' / ' || r.shift_expense_max from clinic_finance.registers r where r.name = 'خزينة سمر';
  insert into so(step, ok, detail) select '4 no opening balance: no shift, no entry, no line on the new account',
    not exists (select 1 from clinic_finance.shifts s where s.register_id = rid) and not exists (select 1 from clinic_finance.lines l where l.account = v_code), null;
  -- 5) nothing else changed
  select md5(string_agg(to_jsonb(r)::text, '|' order by r.id)) into regs_after from clinic_finance.registers r where r.id <> rid;
  select md5(string_agg(c.code || ':' || to_jsonb(c)::text, '|' order by c.code)) into accs_after from clinic_finance.account_config c where c.code <> v_code;
  insert into so(step, ok, detail) values ('5 every other register unchanged (Zamzam included)', regs_after = regs_before, null),
    ('5 every other chart account unchanged (no group created, the parent untouched)', accs_after = accs_before, null);
  insert into so(step, ok, detail) select '6 audit names the owner', exists (select 1 from clinic_finance.audit au where au.entity_id = rid and au.actor = own_admin), null;
end $sm$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, detail from so order by n;
do $c$ begin if exists (select 1 from so where not ok) then raise exception 'not every row passed — nothing kept'; end if; end $c$;
commit;
