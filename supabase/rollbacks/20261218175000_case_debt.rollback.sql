-- Rollback of 20261218175000_case_debt.sql — refuses while any 'shortage' debt exists (decide those first: they are real debts); otherwise
-- exact: trigger + functions dropped, the column / CHECKs removed, NOT NULLs and the saved kind CHECK restored.
begin;
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from clinic_finance.employee_debts where kind = 'shortage') then
    raise exception 'فيه مديونيات عجز اتعملت — قرّر فيها الأول (ملغية/مسددة) قبل الرجوع'; end if;
end $$;
drop trigger zz_cash_case_debt on clinic_finance.cash_cases;
drop function clinic_finance.cash_case_debt_trigger();
drop function clinic_finance.cash_case_debt(uuid, uuid);
alter table clinic_finance.employee_debts drop constraint employee_debts_shortage_shape;
alter table clinic_finance.employee_debts drop column cash_case_id;
alter table clinic_finance.employee_debts drop constraint employee_debts_kind_check;
do $$ declare x record; begin
  for x in select name, def from clinic_finance.case_debt_saved where name like 'null:%' and def = 'NO' loop
    execute format('alter table clinic_finance.employee_debts alter column %I set not null', substr(x.name, 6));
  end loop;
  for x in select name, def from clinic_finance.case_debt_saved where name like 'kind:%' loop
    execute format('alter table clinic_finance.employee_debts add constraint %I %s', substr(x.name, 6), x.def);
  end loop;
  for x in select name, def from clinic_finance.case_debt_saved where name like 'con:%' loop
    execute format('alter table clinic_finance.employee_debts drop constraint %I', substr(x.name, 5));
    execute format('alter table clinic_finance.employee_debts add constraint %I %s', substr(x.name, 5), x.def);
  end loop;
end $$;
drop table clinic_finance.case_debt_saved;
commit;
