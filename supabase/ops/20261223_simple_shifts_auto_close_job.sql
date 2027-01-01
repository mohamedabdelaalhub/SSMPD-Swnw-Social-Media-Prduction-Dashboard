-- NOT RUN. The 04:00 job of simple shifts (20261223170000). Run only on the owner's own words, after the switch is ON.
-- Cron runs in UTC. 04:00 in Cairo is 01:00 UTC in summer and 02:00 UTC in winter, so it is called at 01:05 and 02:05 UTC every day.
-- The function itself decides by the Cairo business day: in winter the 01:05 call (03:05 Cairo) finds nothing to close, in summer the second call does.
-- If it does not run, nothing breaks: each cashier's old shift closes at their next payment (clinic_finance_shift_ensure), or by their own button.
-- It returns counts only, never amounts or names.
begin;
do $$ begin
  if to_regprocedure('clinic_finance.simple_shift_auto_close_run()') is null then raise exception 'طبّق 20261223170000 الأول'; end if;
  if not clinic_finance.simple_shifts_on() then raise exception 'شغّل المفتاح الأول'; end if;
  perform cron.schedule('simple-shifts-auto-close', '5 1,2 * * *', 'select clinic_finance.simple_shift_auto_close_run()');
end $$;
select jobname, schedule, active from cron.job where jobname = 'simple-shifts-auto-close';
commit;
-- to stop it:  select cron.unschedule('simple-shifts-auto-close');
