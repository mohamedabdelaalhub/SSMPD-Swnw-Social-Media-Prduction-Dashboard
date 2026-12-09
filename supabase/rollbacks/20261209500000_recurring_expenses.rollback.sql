-- Rollback of supabase/migrations/20261209500000_recurring_expenses.sql («مصروف شهري متكرر»).
-- Unschedules the daily job and drops the templates, the run log and the functions. The requests the job ALREADY created stay in
-- clinic_finance.requests as ordinary general_expense requests (pending ones can still be approved / rejected from «طلبات الصرف»;
-- approved ones are already posted) — nothing in the books is touched.
begin;
do $r$ begin
  if to_regnamespace('cron') is not null then
    perform cron.unschedule(jobid) from cron.job where jobname = 'ssmpd-recurring-expenses-daily';
  end if;
end $r$;
drop function if exists public.clinic_finance_recurring_expense(text, jsonb);
drop function if exists clinic_finance.recurring_expenses_run(date);
drop function if exists clinic_finance.recurring_can_manage();
drop table if exists clinic_finance.recurring_expense_runs;
drop table if exists clinic_finance.recurring_expenses;
commit;
