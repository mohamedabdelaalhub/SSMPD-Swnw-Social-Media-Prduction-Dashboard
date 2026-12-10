-- Zamzam's main treasury «الخزينة الرئيسية — زمزم» (owner 2026-12-04: «كل فرع ليه خزنته الرئيسية»; 2026-12-09 «نفذ وابعتلي»).
-- Run ONLY AFTER migration 20261210130000_branch_main_treasury is live (it makes every «main treasury» lookup per branch; without it a
-- second main breaks the handover screen) — the script refuses otherwise.
-- Writes (same shape as «إضافة خزينة» in the accounts screen + the platform-custody account helper):
--   1. its own GL account: the first free code 01020102NN under «الصناديق» (01020102), named «الخزينة الرئيسية — زمزم» (asset);
--   2. the register: treasury_kind 'main', branch_id = Zamzam GIVEN EXPLICITLY (b0000000-0000-4000-8000-000000000002 — not the person's
--      selector), petty limit 10,000 like Sono's main (the FM can change it from the screen), created by the owner's account;
--      register_guard sets responsible_role = financial_manager, no employee, no parent, operation 'both';
--   3. one clinic_finance.audit row (action 'register_created_branch_main').
-- Owner 2026-12-10: «بالنسبة لزمزم الخزن زي ما متفق عليه قبل كده خزنة رئيسية وخزن فرعية» — one main + sub-registers, Sono's model.
-- Zamzam's collection registers are NOT created here: each needs its employee (assigned_to). The FM adds them from «إضافة خزينة» and picks
-- «الخزينة الرئيسية — زمزم» as their main — the register then lands on Zamzam automatically (and another branch is refused).
-- Idempotent: Zamzam already has a main → notice, nothing written.
-- ENDS IN ROLLBACK (dry-run). To apply: main chat changes the last line to COMMIT.
begin;
select 'before' as step, r.name, r.treasury_kind, r.account_code, b.name_ar as branch from clinic_finance.registers r
  join clinic_finance.branch_list b on b.id = r.branch_id where r.treasury_kind = 'main' order by r.created_at;
do $$
declare
  zm uuid := 'b0000000-0000-4000-8000-000000000002'; owner_admin uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92';
  parent text := '01020102'; v_code text; reg uuid; nm text := 'الخزينة الرئيسية — زمزم';
begin
  if to_regclass('clinic_finance.branch_main_saved_defs') is null then
    raise exception 'طبّق migration 20261210130000_branch_main_treasury الأول — من غيرها خزينة رئيسية تانية بتكسر شاشة التسليم'; end if;
  if not exists (select 1 from clinic_finance.branch_list where id = zm and active) then raise exception 'فرع زمزم مش موجود أو مش مفعّل'; end if;
  if not exists (select 1 from public.admins where id = owner_admin and active) then raise exception 'حساب المالك مش موجود'; end if;
  if exists (select 1 from clinic_finance.registers where treasury_kind = 'main' and branch_id = zm) then
    raise notice 'زمزم ليها خزينة رئيسية بالفعل — مفيش حاجة اتكتبت'; return; end if;
  if not exists (select 1 from clinic_finance.account_config where code = parent and not is_postable) then
    raise exception 'حساب «الصناديق» % مش موجود كحساب تجميع — راجع الشجرة', parent; end if;
  for n in 1 .. 99 loop
    v_code := parent || lpad(n::text, 2, '0');
    exit when not exists (select 1 from clinic_finance.accounts a where a.code = v_code);
    v_code := null;
  end loop;
  if v_code is null then raise exception 'مفيش كود حساب فاضي تحت %', parent; end if;
  insert into clinic_finance.accounts(code, name, kind) values (v_code, nm, 'asset');
  insert into clinic_finance.account_config(code, parent_code, is_system) values (v_code, parent, false);
  insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, branch_id)
    values (nm, 10000, owner_admin, 'main', v_code, zm) returning id into reg;
  if (select branch_id from clinic_finance.registers where id = reg) <> zm then raise exception 'الخزينة اتسجلت على فرع غلط'; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (owner_admin, 'register_created_branch_main', reg, jsonb_build_object('branch', zm, 'account', v_code,
            'reason', 'قرار المالك 2026-12-04: «كل فرع ليه خزنته الرئيسية» — 2026-12-09 «نفذ وابعتلي»'));
end $$;
select 'after' as step, r.name, r.treasury_kind, r.account_code, b.name_ar as branch, r.responsible_role, r.petty_limit from clinic_finance.registers r
  join clinic_finance.branch_list b on b.id = r.branch_id where r.treasury_kind = 'main' order by r.created_at;
select 'check' as step,
  (select count(*) from clinic_finance.registers where treasury_kind = 'main' and branch_id = 'b0000000-0000-4000-8000-000000000002') = 1 as zamzam_has_one_main,
  (select count(*) from clinic_finance.registers where treasury_kind = 'main' and branch_id = public.default_branch_id()) = 1 as sono_main_unchanged,
  exists (select 1 from clinic_finance.registers r join clinic_finance.account_config c on c.code = r.account_code
           where r.treasury_kind = 'main' and r.branch_id = 'b0000000-0000-4000-8000-000000000002' and c.parent_code = '01020102' and c.active) as own_account,
  (select clinic_finance.handover_booking_base(current_date, current_date) ? 'treasury_main') as handover_screen_works;
rollback;
