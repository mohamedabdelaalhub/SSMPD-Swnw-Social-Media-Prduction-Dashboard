-- Rollback of 20261215900000_home_visit_transport: restores clinic_finance_shift_expense, report_service_profit and the item list exactly.
-- Refused once a home_transport expense exists (the restored list would no longer know the item) or if a wrapper was re-wrapped.
begin;
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from clinic_finance.requests where payload->>'item' = 'home_transport') then
    raise exception 'الرجوع ممنوع: فيه مصروفات «مواصلات زيارة منزلية» اتسجلت'; end if;
  if position('home_visit_transport wrapper' in pg_get_functiondef('public.clinic_finance_shift_expense(text,jsonb)'::regprocedure)) = 0
     or position('home_visit_transport wrapper' in pg_get_functiondef('public.report_service_profit(date,date,uuid)'::regprocedure)) = 0 then
    raise exception 'الرجوع ممنوع: الدوال اتلفّت تاني بعد الملف ده'; end if;
end $$;
drop function public.clinic_reception_home_transport(uuid, date, date);
drop function public.report_service_profit(date, date, uuid);
alter function clinic_finance.service_profit_before_transport(date, date, uuid) set schema public;
alter function public.service_profit_before_transport(date, date, uuid) rename to report_service_profit;
revoke all on function public.report_service_profit(date, date, uuid) from public, anon;
grant execute on function public.report_service_profit(date, date, uuid) to authenticated;
drop function public.clinic_finance_shift_expense(text, jsonb);
alter function clinic_finance.shift_expense_before_transport(text, jsonb) set schema public;
alter function public.shift_expense_before_transport(text, jsonb) rename to clinic_finance_shift_expense;
revoke all on function public.clinic_finance_shift_expense(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_shift_expense(text, jsonb) to authenticated;
drop function clinic_finance.home_visit_for_transport(uuid, uuid);
do $$ begin execute (select def from clinic_finance.home_transport_saved_defs where name = 'shift_expense_items'); end $$;
drop table clinic_finance.home_transport_saved_defs;
commit;
