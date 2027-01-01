-- OPS (P1 backfill) — every APPROVED cash-case settlement «على الموظف» (settle_kind 'shortage_employee') that has no employee-debt row yet
-- gets one through clinic_finance.cash_case_debt (20261218175000): approved debt, 1 installment this month, the payroll advance. No ledger
-- line (1142 was debited by the settlement). Cases whose responsible admin is not a person in HR are LISTED for the owner, not created.
-- DRY-RUN as shipped (ROLLBACK). Real run = COMMIT — only with the owner's words in the main chat.
begin;
set local lock_timeout = '10s';
create temp table t_bf(case_id uuid, employee text, amount numeric, debt_id uuid, note text) on commit drop;
do $$
declare c record; v uuid;
begin
  if to_regprocedure('clinic_finance.cash_case_debt(uuid,uuid)') is null then raise exception 'طبّق 20261218175000 الأول'; end if;
  for c in select x.*, a.name employee from clinic_finance.cash_cases x left join public.admins a on a.id = x.responsible_id
            where x.settle_status = 'approved' and x.settle_kind = 'shortage_employee'
              and not exists (select 1 from clinic_finance.employee_debts d where d.cash_case_id = x.id) order by x.settle_reviewed_at loop
    v := clinic_finance.cash_case_debt(c.id, c.settle_reviewed_by);
    insert into t_bf values (c.id, c.employee,
      (select coalesce(sum(l.debit), 0) from clinic_finance.lines l where l.entry_id = c.settle_entry_id and l.account = '1142'), v,
      case when v is null then 'مش متسجّل في الموارد البشرية (أو مفيش قيد 1142) — للمالك يقرر' else 'اتعملت مديونية' end);
  end loop;
end $$;
select left(case_id::text, 8) case_id, employee, amount, left(debt_id::text, 8) debt_id, note from t_bf order by note, employee;
select 'employee 1142 vs debts' t, (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1142') balance_1142,
       (select coalesce(sum(amount), 0) from clinic_finance.employee_debts where status = 'approved') approved_debts;
rollback;   -- DRY-RUN. Real run: COMMIT (owner's words).
