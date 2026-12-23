-- Rollback of 20261223240000_one_cash_book_step1.sql: nothing else uses these; the saved nightly results go with the table.
begin;
set local lock_timeout = '5s';
-- >>> body >>>
do $$ begin
  if to_regprocedure('cron.unschedule(text)') is not null and exists (select 1 from cron.job where jobname = 'ssmpd-cash-check-nightly') then
    perform cron.unschedule('ssmpd-cash-check-nightly');
  end if;
end $$;
drop function clinic_finance.cash_check_run();
drop function clinic_finance.cash_check();
drop table clinic_finance.cash_check_runs;
drop function clinic_finance.case_state(uuid);
drop function clinic_finance.shift_difference(uuid);
drop function clinic_finance.drawer_now(uuid);
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
