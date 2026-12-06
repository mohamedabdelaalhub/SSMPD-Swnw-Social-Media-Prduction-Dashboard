-- APPLY (COMMIT) — scripts/sql/cash-drawers-cleanup-2026-12-06.apply.sql — only after #1223 is applied, the dry-run passed, and the open drawers were handed over
begin;
-- «تنظيف الخزن قبل استلام مريم» (owner 2026-12-06 via main chat 7: «موافق على شطب الفروق ونضّف الخزن»; the financial manager: «مفيهاش عجز
-- حقيقى على حد … عاوز انظف كل دا»). Runs AFTER #1223 (20261206610000: open cases = the shift's own difference, duplicates closed).
-- Only the OFFICIAL paths, no general manual entry:
--   1) every open case (recorded / reviewed / responsibility) of a collection drawer → public.clinic_finance_case_step as the financial
--      manager: «مراجعة» → «خطأ إجراءات» (process_error, nobody charged) → «تصحيح السجلات» (correct_records);
--   2) every decided case whose settlement amount > 0 (clinic_finance.case_settle_amount — capped so the drawer book never passes 0) →
--      public.clinic_finance_case_settle: request by the financial manager (shortage → «مصروف عجز الخزينة» 5227 / surplus → «إيراد فروق
--      زيادة الخزينة» 4119), approved by the OWNER (maker ≠ checker). Never «على الموظف»; no salary deduction.
-- A drawer with an OPEN shift is skipped (its cashier hands over / closes first, then run again). Every step is audited by the functions.
do $$
declare fm uuid; fm_u uuid; own_u uuid; c record; amt numeric; x jsonb;
begin
  if to_regclass('clinic_finance.cash_case_fixes') is null then raise exception 'طبّق #1223 (تصليح مبالغ الحالات القديمة) الأول'; end if;
  select id, user_id into fm, fm_u from public.admins where active and role = 'financial_manager' and user_id is not null order by created_at limit 1;
  select user_id into own_u from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active;
  if fm_u is null or own_u is null then raise exception 'حساب المدير المالي أو المالك مش موجود'; end if;
  create temp table cl_before on commit drop as
    select r.id, r.name, clinic_finance.treasury_balance(r.id) book, clinic_finance.case_settle_book(r.id) closed_book,
           exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open') has_open
      from clinic_finance.registers r where r.treasury_kind = 'collection';
  create temp table cl_log(case_id uuid, register text, step text, amount numeric, note text) on commit drop;
  -- 1) close every open case as a process error (financial manager)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  for c in select x.id, x.status, r.name reg, s.cashier_id from clinic_finance.cash_cases x join clinic_finance.shifts s on s.id = x.shift_id
             join clinic_finance.registers r on r.id = s.register_id join cl_before b on b.id = r.id
            where r.treasury_kind = 'collection' and not b.has_open and x.status <> 'decided' order by s.opened_at loop
    if c.cashier_id = fm then raise exception 'المدير المالي هو كاشير وردية الحالة % — لازم حد تاني', c.id; end if;
    if c.status = 'recorded' then perform public.clinic_finance_case_step(c.id, 'review', 'تنظيف الخزن قبل استلام مريم — مراجعة (أمر المالك 2026-12-06)'); end if;
    if c.status in ('recorded', 'reviewed') then perform public.clinic_finance_case_step(c.id, 'responsibility', 'خطأ إجراءات / تسليم وردية غلط — مفيش عجز حقيقي على حد (المدير المالي، أمر المالك 2026-12-06)', 'process_error', null); end if;
    perform public.clinic_finance_case_step(c.id, 'decision', 'تصحيح السجلات — شطب بأمر المالك 2026-12-06 «موافق على شطب الفروق ونضّف الخزن»', null, null, 'correct_records');
    insert into cl_log values (c.id, c.reg, 'closed: process_error / correct_records', null, null);
  end loop;
  -- 2) settle every decided case that still moves the book (in shift order, capped at 0): maker = financial manager, checker = owner
  for c in select x.id, x.difference, x.settle_status, x.carried_duplicate, r.name reg from clinic_finance.cash_cases x join clinic_finance.shifts s on s.id = x.shift_id
             join clinic_finance.registers r on r.id = s.register_id join cl_before b on b.id = r.id
            where r.treasury_kind = 'collection' and not b.has_open and x.status = 'decided' and x.settle_status is distinct from 'approved'
              and x.settle_status is distinct from 'pending' and not x.carried_duplicate
              and coalesce(clinic_finance.shift_own_difference(x.shift_id), x.difference) <> 0   -- a shift that made no difference is never the one settled
            order by s.opened_at loop
    amt := clinic_finance.case_settle_amount(c.id);
    if coalesce(amt, 0) <= 0 then insert into cl_log values (c.id, c.reg, 'no settlement (book already at 0)', 0, null); continue; end if;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
    x := public.clinic_finance_case_settle('request', jsonb_build_object('id', c.id, 'kind', case when c.difference > 0 then 'surplus_income' else 'shortage_expense' end,
           'note', 'شطب فرق خزينة — تنظيف الخزن قبل استلام مريم (أمر المالك 2026-12-06)'), gen_random_uuid());
    perform set_config('request.jwt.claims', jsonb_build_object('sub', own_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', own_u::text, true);
    x := public.clinic_finance_case_settle('review', jsonb_build_object('id', c.id, 'approve', true, 'note', 'اعتماد المالك — «موافق على شطب الفروق ونضّف الخزن»'), gen_random_uuid());
    insert into cl_log values (c.id, c.reg, case when c.difference > 0 then 'settled: surplus → 4119' else 'settled: shortage → 5227' end, amt, x::text);
  end loop;
  -- checks: every drawer without an open shift is at 0, nothing on any employee, no manual journal
  if exists (select 1 from cl_before b where not b.has_open and clinic_finance.treasury_balance(b.id) <> 0) then
    raise exception 'خزنة لسه رصيدها مش صفر: %', (select string_agg(b.name || ' = ' || clinic_finance.treasury_balance(b.id), '، ') from cl_before b where not b.has_open and clinic_finance.treasury_balance(b.id) <> 0); end if;
  if exists (select 1 from clinic_finance.cash_cases x join cl_log l on l.case_id = x.id where x.settle_kind = 'shortage_employee' or x.responsibility = 'employee') then
    raise exception 'حالة اتحمّلت على موظف — مش مسموح'; end if;
end $$;
select b.name as register, b.book as book_before, clinic_finance.treasury_balance(b.id) as book_after, b.has_open as open_shift_skipped,
       (select coalesce(sum(l.amount), 0) from cl_log l where l.register = b.name and l.step like 'settled%') as written_off
  from cl_before b order by b.name;
select step, count(*), sum(amount) from cl_log group by step order by step;
select (select coalesce(sum(amount), 0) from cl_log where step like 'settled: shortage%') as total_shortage_written_off,
       (select coalesce(sum(amount), 0) from cl_log where step like 'settled: surplus%') as total_surplus_booked;
commit;
