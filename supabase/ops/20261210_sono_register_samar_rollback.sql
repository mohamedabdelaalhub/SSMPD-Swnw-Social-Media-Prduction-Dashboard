-- ROLLBACK of 20261210_sono_register_samar_apply.sql: removes ONLY what it added — the register «خزينة سمر» and its chart account
-- «خزينة سمر — تحصيل» — and only while nothing was ever posted on them (no shift, no line). The audit / journal_operations rows stay as history.
begin;
set local lock_timeout = '5s';
do $r$
declare rid uuid; v_code text;
begin
  select id, account_code into rid, v_code from clinic_finance.registers where name = 'خزينة سمر';
  if rid is null then raise exception '«خزينة سمر» مش موجودة — مفيش حاجة ترجع'; end if;
  if exists (select 1 from clinic_finance.shifts where register_id = rid) then raise exception 'الخزينة اتفتح عليها وردية — مايترجعش من هنا'; end if;
  if exists (select 1 from clinic_finance.lines where account = v_code) then raise exception 'الحساب عليه قيود — مايترجعش من هنا'; end if;
  if (select name from clinic_finance.accounts where code = v_code) <> 'خزينة سمر — تحصيل' then raise exception 'حساب الخزينة مش اللي اتعمل للخزينة دي — راجع'; end if;
  delete from clinic_finance.registers where id = rid;
  delete from clinic_finance.account_config where code = v_code;
  delete from clinic_finance.accounts where code = v_code;
end $r$;
commit;
