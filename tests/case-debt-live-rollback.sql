-- LIVE DRY-RUN of 20261218175000_case_debt.sql — everything ROLLS BACK. Self-contained: a throwaway ended shift on a real collection drawer,
-- a throwaway settlement entry (Dr 1142 / Cr drawer) and a cash case «على الموظف» for a real HR person with an admin login, approved here.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.employee_debts') is null or to_regprocedure('clinic_finance.employee_debt_materialize(uuid)') is null
     or to_regclass('clinic_finance.cash_cases') is null then raise exception 'طبّق مديونية الموظف وفروق الخزينة الأول'; end if;
  if to_regprocedure('clinic_finance.cash_case_debt(uuid,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.case_debt_saved(name text primary key, def text not null);
alter table clinic_finance.case_debt_saved enable row level security;
revoke all on clinic_finance.case_debt_saved from public, anon, authenticated;
do $$
declare c record; n int := 0;
begin
  for c in select conname, pg_get_constraintdef(oid) d from pg_constraint
            where conrelid = 'clinic_finance.employee_debts'::regclass and contype = 'c' and pg_get_constraintdef(oid) ~ '\mkind\M' and pg_get_constraintdef(oid) like '%''convert''%'
              and pg_get_constraintdef(oid) not like '%payment_id%' loop
    insert into clinic_finance.case_debt_saved values ('kind:' || c.conname, c.d);
    execute format('alter table clinic_finance.employee_debts drop constraint %I', c.conname);
    n := n + 1;
  end loop;
  if n <> 1 then raise exception 'قيد نوع المديونية اتغيّر (لقيته % مرة)', n; end if;
end $$;
alter table clinic_finance.employee_debts add constraint employee_debts_kind_check check (kind in ('service', 'convert', 'shortage'));
-- the live «invoice or visit» CHECK of 20261208150000 (service at arrival) must also let a shortage debt in — saved, then widened
do $$ declare d text; begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_finance.employee_debts'::regclass and conname = 'employee_debts_invoice_or_visit';
  if d is not null then
    insert into clinic_finance.case_debt_saved values ('con:employee_debts_invoice_or_visit', d);
    alter table clinic_finance.employee_debts drop constraint employee_debts_invoice_or_visit;
    alter table clinic_finance.employee_debts add constraint employee_debts_invoice_or_visit
      check (invoice_id is not null or (kind = 'service' and visit_id is not null) or kind = 'shortage');
  end if;
end $$;
insert into clinic_finance.case_debt_saved
  select 'null:' || column_name, is_nullable from information_schema.columns
   where table_schema = 'clinic_finance' and table_name = 'employee_debts' and column_name in ('workspace_id', 'patient_id', 'invoice_id');
alter table clinic_finance.employee_debts alter column workspace_id drop not null, alter column patient_id drop not null, alter column invoice_id drop not null;
alter table clinic_finance.employee_debts add column cash_case_id uuid unique references clinic_finance.cash_cases(id);
alter table clinic_finance.employee_debts add constraint employee_debts_shortage_shape check (
  kind = 'shortage' and cash_case_id is not null
  or kind in ('service', 'convert') and workspace_id is not null and patient_id is not null);   -- their invoice rule stays where it was

create function clinic_finance.cash_case_debt(p_case uuid, p_actor uuid default null) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare c clinic_finance.cash_cases%rowtype; pr clinic_people.people%rowtype; amt numeric; v uuid; reg text; m0 date;
begin
  select * into c from clinic_finance.cash_cases where id = p_case;
  if not found or c.settle_status is distinct from 'approved' or c.settle_kind is distinct from 'shortage_employee' then return null; end if;
  if exists (select 1 from clinic_finance.employee_debts where cash_case_id = c.id) then return (select id from clinic_finance.employee_debts where cash_case_id = c.id); end if;
  select * into pr from clinic_people.people where admin_id = c.responsible_id;
  if not found then return null; end if;                                  -- not in HR: listed by the backfill script for the owner
  amt := round(coalesce((select sum(l.debit) from clinic_finance.lines l where l.entry_id = c.settle_entry_id and l.account = '1142'), 0), 2);
  if amt <= 0 then return null; end if;
  select r.name into reg from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = c.shift_id;
  m0 := date_trunc('month', (now() at time zone 'Africa/Cairo'))::date;
  insert into clinic_finance.employee_debts(kind, person_id, person_name, relation, amount, months, first_month, reason, status,
                                            requested_by, requested_at, token, reviewed_by, reviewed_at, review_note, entry_id, cash_case_id)
  values ('shortage', pr.id, pr.full_name, 'نفسه', amt, 1, m0, left('عجز خزينة — ' || coalesce(reg, 'درج'), 300), 'approved',
          coalesce(c.settle_by, p_actor, c.settle_reviewed_by), coalesce(c.settle_at, now()), gen_random_uuid(),
          coalesce(c.settle_reviewed_by, p_actor), coalesce(c.settle_reviewed_at, now()), 'تسوية فرق خزينة «على الموظف»', c.settle_entry_id, c.id)
  returning id into v;
  insert into clinic_finance.employee_debt_installments(debt_id, month, amount) values (v, m0, amt);
  perform clinic_finance.employee_debt_materialize(pr.id);
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  values (coalesce(p_actor, c.settle_reviewed_by), 'employee_debt_from_case', v, jsonb_build_object('case_id', c.id, 'amount', amt, 'person_id', pr.id));
  return v;
end $$;
revoke all on function clinic_finance.cash_case_debt(uuid, uuid) from public, anon, authenticated;

create function clinic_finance.cash_case_debt_trigger() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.settle_status = 'approved' and old.settle_status is distinct from 'approved' and new.settle_kind = 'shortage_employee' then
    perform clinic_finance.cash_case_debt(new.id, new.settle_reviewed_by);
  end if;
  return null;
end $$;
revoke all on function clinic_finance.cash_case_debt_trigger() from public, anon, authenticated;
create trigger zz_cash_case_debt after update on clinic_finance.cash_cases for each row execute function clinic_finance.cash_case_debt_trigger();
-- <<< body <<<
do $$ declare pid uuid; pr clinic_people.people%rowtype; reg uuid; s uuid; e uuid; cs uuid; fm uuid; acc uuid; d clinic_finance.employee_debts%rowtype; n0 bigint; begin
  -- a real HR person who is the custodian of a collection drawer with no running shift (the shift guard wants cashier = custodian)
  select p.id, r.id into pid, reg from clinic_people.people p join public.admins a on a.id = p.admin_id
    join clinic_finance.registers r on r.assigned_to = p.admin_id and r.treasury_kind = 'collection'
   where a.active and p.finance_subject is not null
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = r.assigned_to or x.register_id = r.id) and x.status = 'open' and x.ended_at is null and not x.is_main)
   order by p.full_name limit 1;
  select * into pr from clinic_people.people where id = pid;
  select id into fm from public.admins where active and role in ('financial_manager', 'super_admin') and id <> pr.admin_id order by role limit 1;
  select id into acc from public.admins where active and role = 'accountant' and id not in (pr.admin_id, fm) limit 1;
  if pr.id is null or reg is null or fm is null then raise exception 'مفيش موظف في الموارد البشرية بحساب دخول أو خزينة تحصيل أو مدير مالي للتجربة'; end if;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, status, ended_at) values (reg, pr.admin_id, gen_random_uuid(), 0, 'open', now()) returning id into s;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('cash_case_settlement', gen_random_uuid(), 'dry-run settle', s, fm) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1142', 7, 0), (e, '1111', 0, 7);
  alter table clinic_finance.cash_cases disable trigger cash_case_new_difference;
  insert into clinic_finance.cash_cases(shift_id, difference, status, responsibility, responsible_id, decision, settle_status, settle_kind, settle_by, settle_reviewed_by, settle_entry_id)
    values (s, -7, 'decided', 'employee', pr.admin_id, 'refer_management', 'pending', 'shortage_employee', coalesce(acc, fm), fm, e) returning id into cs;
  alter table clinic_finance.cash_cases enable trigger cash_case_new_difference;
  select count(*) into n0 from clinic_finance.lines;
  update clinic_finance.cash_cases set settle_status = 'approved', settle_reviewed_at = now() where id = cs;
  select * into d from clinic_finance.employee_debts where cash_case_id = cs;
  insert into t_res values ('01 approval creates one shortage debt', d.id is not null and d.kind = 'shortage' and d.amount = 7 and d.status = 'approved', coalesce(d.kind, 'none') || ' ' || coalesce(d.amount::text, ''));
  insert into t_res values ('02 its payroll advance + 1 installment', d.advance_id is not null and (select count(*) from clinic_finance.employee_debt_installments where debt_id = d.id) = 1, '');
  insert into t_res values ('03 no new ledger line', (select count(*) from clinic_finance.lines) = n0, '');
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
