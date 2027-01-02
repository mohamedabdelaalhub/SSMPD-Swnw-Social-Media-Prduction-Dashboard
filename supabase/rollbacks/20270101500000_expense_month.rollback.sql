-- Exact rollback of 20270101500000_expense_month. Refused once an expense has been carried to another month or an approver has chosen one (the record would be lost).
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_finance.expense_months') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.expense_months) or exists (select 1 from clinic_finance.expense_month_choices) or exists (select 1 from clinic_finance.lines where account in ('1144', '2136')) then
    raise exception 'فيه مصروف اتحسب على شهر تاني — الرجوع ممنوع'; end if;
end $$;
drop function public.clinic_finance_charge_month(text, jsonb);
drop trigger charge_month_blocks_close on clinic_finance.periods;
drop trigger charge_month_post on clinic_finance.requests;
drop trigger charge_month_check on clinic_finance.requests;
drop trigger charge_month_check on clinic_finance.business_requests;
drop trigger ac_charge_month on clinic_finance.entries;
drop function clinic_finance.charge_blocks_close(), clinic_finance.charge_request_post(), clinic_finance.charge_entry_day(), clinic_finance.charge_request_check(),
  clinic_finance.charge_shares(numeric, date, date, date), clinic_finance.charge_plan(text, uuid), clinic_finance.charge_check(date, date, date), clinic_finance.charge_day(date, date),
  clinic_finance.month_parse(text), clinic_finance.month_label(date);
drop table clinic_finance.expense_months;
drop table clinic_finance.expense_month_choices;
delete from clinic_finance.account_config where code in ('1144', '2136');
delete from clinic_finance.accounts where code in ('1144', '2136');
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
