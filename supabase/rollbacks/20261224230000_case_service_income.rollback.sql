-- Rollback of 20261224230000_case_service_income.sql. Refused once a case was closed this way: its entry would stay without a kind.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.clinic_finance_owner_case_service(text,jsonb,uuid)') is null then raise exception 'الملف مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.cash_cases where settle_kind = 'service_income') then raise exception 'فيه زيادة اتسجلت إيراد خدمة — الرجوع ممنوع'; end if;
end $$;
drop function public.clinic_finance_owner_case_service(text, jsonb, uuid);
alter table clinic_finance.cash_cases drop constraint cash_cases_settle_kind_check;
alter table clinic_finance.cash_cases add constraint cash_cases_settle_kind_check
  check (settle_kind in ('surplus_income', 'shortage_expense', 'shortage_employee'));
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
