-- «خزينة تحصيل باسم المالك» (owner 2026-11-30: «اعمل التصميم، وخزينة التحصيل معاه» + «موافق … والحدود أنا اللي أحددها»).
-- DATA, not a migration: creates ONE collection register assigned to the super admin (bd5a528f…), delivering to the existing main treasury,
-- with its own new asset account — through the SAME commands the «الحسابات ← الخزائن ← إضافة خزينة» screen uses, run AS the owner:
--   1. clinic_finance_ledger_command('account_create', auto_code under the parent group of the existing collection registers' accounts)
--   2. clinic_finance_treasury_command('register_save', collection, assigned_to = owner, parent = the main register)
-- The register trigger adds the account to cash_accounts. Shift-expense limits keep the column defaults (500 / 300) — the owner changes them
-- himself from «مصروفات الوردية ← تعديل هامش» (his decision). Nothing else is touched.
-- Run as postgres. As written it ENDS WITH ROLLBACK (dry-run). For the real apply, change the last line to  commit;
-- Output: ONE table (step, ok, detail).
do $$ begin
  if not exists (select 1 from public.admins where (id::text like 'bd5a528f%' or user_id::text like 'bd5a528f%') and active) then raise exception 'super admin bd5a528f not found'; end if;
  if not exists (select 1 from clinic_finance.registers where treasury_kind = 'main') then raise exception 'no main treasury'; end if;
end $$;

begin;
create temp table ocr_out(n serial, step text, ok boolean, detail text) on commit drop;
grant insert, select on ocr_out to authenticated; grant usage on sequence ocr_out_n_seq to authenticated;

do $$
declare sa uuid; sub uuid; nm text; main_id uuid; parent text; acc jsonb; reg jsonb; v_code text;
begin
  select id, user_id, coalesce(nullif(trim(name), ''), 'المالك') into sa, sub, nm from public.admins where (id::text like 'bd5a528f%' or user_id::text like 'bd5a528f%') and active limit 1;
  if exists (select 1 from clinic_finance.registers where treasury_kind = 'collection' and assigned_to = sa) then
    insert into ocr_out(step, ok, detail) select '0 already has one', true, string_agg(name, ' · ') from clinic_finance.registers where treasury_kind = 'collection' and assigned_to = sa;
    return;
  end if;
  select id into main_id from clinic_finance.registers where treasury_kind = 'main' order by created_at limit 1;
  select c.parent_code into parent from clinic_finance.registers r join clinic_finance.account_config c on c.code = r.account_code
   where r.treasury_kind = 'collection' and r.account_code is not null order by r.created_at desc limit 1;
  if parent is null then insert into ocr_out(step, ok, detail) values ('1 account parent', false, 'no collection register with an account to place the new one beside'); return; end if;

  -- next free code beside the existing collection accounts (last sibling + 1, same length)
  select lpad((max(c.code)::numeric + 1)::text, length(max(c.code)), '0') into v_code from clinic_finance.account_config c where c.parent_code = parent and c.code ~ '^[0-9]+$';
  while v_code is null or exists (select 1 from clinic_finance.accounts a2 where a2.code = v_code) loop v_code := lpad((coalesce(v_code, parent || '00')::numeric + 1)::text, length(coalesce(v_code, parent || '00')), '0'); end loop;
  perform set_config('request.jwt.claims', json_build_object('sub', sub, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sub::text, true);
  perform set_config('test.admin', sub::text, true); -- local test harness only (ignored on live)
  execute 'set local role authenticated';
  acc := public.clinic_finance_ledger_command('account_create', jsonb_build_object('code', v_code, 'parent_code', parent, 'name', 'خزينة تحصيل — ' || nm,
           'kind', 'asset', 'is_postable', true, 'active', true), gen_random_uuid());
  reg := public.clinic_finance_treasury_command('register_save', jsonb_build_object('name', 'خزينة تحصيل — ' || nm, 'treasury_kind', 'collection', 'account_code', v_code,
           'assigned_to', sa, 'parent_register_id', main_id, 'limit', 0), gen_random_uuid());
  execute 'reset role';
  insert into ocr_out(step, ok, detail) values ('1 account created as the owner', v_code is not null, 'code ' || coalesce(v_code, '?') || ' under ' || parent);
  insert into ocr_out(step, ok, detail) select '2 register created as the owner', r.treasury_kind = 'collection' and r.assigned_to = sa and r.parent_register_id = main_id
         and exists (select 1 from clinic_finance.cash_accounts x where x.code = r.account_code),
         r.name || ' · limits ' || coalesce(to_jsonb(r)->>'shift_expense_allowance', '-') || ' / ' || coalesce(to_jsonb(r)->>'shift_expense_max', '-') || ' (owner sets them)'
    from clinic_finance.registers r where r.id = (reg->>'id')::uuid;
end $$;

select step, ok, detail from ocr_out order by n;
rollback;
