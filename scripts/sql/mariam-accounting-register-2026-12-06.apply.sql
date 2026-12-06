-- Owner 2026-12-06 (relayed by main chat 7): «اعمل خزينة تحصيل باسم مريم» — the accountant Mariam Hisham (admin 55b4f324, role accountant)
-- receives the staff's collections (peer handover «تسليم تحصيل لزميل») and hands them to the main treasury («إنهاء الوردية»).
-- New collection register «خزينة مريم — الحسابات», assigned to 55b4f324, parent = الخزينة الرئيسية (055cee1f), same branch as the
-- reception registers (it takes the parent's branch — stamp_branch). The reception account ab667624 and «خزينة مريم» are NOT touched.
-- Through the REAL paths, as the owner (super admin):
--   1. public.clinic_finance_ledger_command('account_child', auto_code) — a new postable asset account under 01020102 «الصناديق»
--      (next free code, 0102010201 when read on 2026-12-06), named «خزينة مريم — الحسابات — تحصيل».
--   2. public.clinic_finance_treasury_command('register_save') — the register (register_guard: active asset account, active assignee,
--      main parent; operation_mode forced to 'receive'; the account is added to cash_accounts).
-- Checks: name / kind / mode / account / assignee / parent / branch = the reception registers' branch; the account is a cash account with
-- no lines; NO entries / lines / shifts were created by this script. Prints AFTER.
-- ENDS IN ROLLBACK (dry-run). The apply copy is identical except the last line (COMMIT).
begin;
set local lock_timeout = '5s';
do $$
declare
  owner_u uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active and role = 'super_admin');
  mariam constant uuid := '55b4f324-bb44-4890-9a4c-e5b4fcb1f750';
  main_reg constant uuid := '055cee1f-8fc5-4ed9-a20b-5b94849355a3';
  nm constant text := 'خزينة مريم — الحسابات';
  e0 bigint; l0 bigint; s0 bigint; acc jsonb; v_code text; reg jsonb; r clinic_finance.registers%rowtype; br uuid;
begin
  if owner_u is null then raise exception 'حساب المالك مش موجود أو مش سوبر أدمن'; end if;
  if not exists (select 1 from public.admins where id = mariam and active and role = 'accountant') then raise exception 'حساب مريم (محاسب) مش موجود أو مش مفعّل'; end if;
  if exists (select 1 from clinic_finance.registers where name = nm) then raise exception 'الخزينة «%» موجودة قبل كده', nm; end if;
  if exists (select 1 from clinic_finance.registers where assigned_to = mariam) then raise exception 'فيه خزينة مربوطة بحساب مريم المحاسب قبل كده'; end if;
  if not exists (select 1 from clinic_finance.registers where id = main_reg and treasury_kind = 'main') then raise exception 'الخزينة الرئيسية مش موجودة'; end if;
  select branch_id into br from clinic_finance.registers where treasury_kind = 'collection' and name in ('خزينة زينة', 'خزينة مازن', 'خزينة منار') group by branch_id having count(*) >= 1 order by count(*) desc limit 1;
  select count(*) into e0 from clinic_finance.entries; select count(*) into l0 from clinic_finance.lines; select count(*) into s0 from clinic_finance.shifts;

  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', owner_u::text, true);
  execute 'set local role authenticated';
  acc := public.clinic_finance_ledger_command('account_child', jsonb_build_object('parent_code', '01020102', 'kind', 'asset',
           'name', 'خزينة مريم — الحسابات — تحصيل', 'is_postable', true, 'active', true, 'auto_code', true), md5('mariam-accounting-register-2026-12-06|account')::uuid);
  v_code := acc->>'code';
  reg := public.clinic_finance_treasury_command('register_save', jsonb_build_object('name', nm, 'limit', 0, 'treasury_kind', 'collection',
           'account_code', v_code, 'assigned_to', mariam, 'parent_register_id', main_reg), md5('mariam-accounting-register-2026-12-06|register')::uuid);
  execute 'reset role';

  select * into r from clinic_finance.registers where id = (reg->>'id')::uuid;
  raise notice 'ACCOUNT % (group %), REGISTER % «%»', v_code, acc->>'group_code', r.id, r.name;
  if r.id is null or r.name <> nm or r.treasury_kind <> 'collection' or r.operation_mode <> 'receive' or r.account_code <> v_code
     or r.assigned_to <> mariam or r.parent_register_id <> main_reg then raise exception 'CHECK: بيانات الخزينة مش مظبوطة: %', to_jsonb(r); end if;
  if r.branch_id is distinct from br or r.branch_id is distinct from (select branch_id from clinic_finance.registers where id = main_reg) then
    raise exception 'CHECK: الفرع % مش زي فرع خزن الاستقبال %', r.branch_id, br; end if;
  if acc->>'group_code' is not null then raise exception 'CHECK: اتعمل حساب تجميع جديد % — مش متوقع', acc->>'group_code'; end if;
  if not exists (select 1 from clinic_finance.accounts a join clinic_finance.account_config c on c.code = a.code
                  where a.code = v_code and a.kind = 'asset' and c.parent_code = '01020102' and c.is_postable and c.active and not c.archived) then
    raise exception 'CHECK: الحساب % مش تحت «الصناديق» أو مش حساب حركة', v_code; end if;
  if not clinic_finance.is_cash_account(v_code) then raise exception 'CHECK: الحساب % مش متسجّل كحساب نقدية', v_code; end if;
  if (select count(*) from clinic_finance.entries) <> e0 or (select count(*) from clinic_finance.lines) <> l0 or (select count(*) from clinic_finance.shifts) <> s0
     or exists (select 1 from clinic_finance.lines where account = v_code) then raise exception 'CHECK: اتعملت قيود أو ورديات — مش متوقع'; end if;
  raise notice 'CHECKS OK — no entries, no lines, no shifts; branch %', r.branch_id;
end $$;
select 'AFTER' phase, r.id, r.name, r.treasury_kind, r.operation_mode, r.account_code, a.name account_name, r.assigned_to, (select name from public.admins where id = r.assigned_to) assignee,
       (select name from clinic_finance.registers where id = r.parent_register_id) parent, r.branch_id
  from clinic_finance.registers r join clinic_finance.accounts a on a.code = r.account_code where r.name = 'خزينة مريم — الحسابات';
commit;   -- apply (owner «اعمل خزينة تحصيل باسم مريم»)
