-- Rollback of 20261223180000_simple_shifts_who_holds.sql. Only reminders are lost; no money row is touched.
-- It refuses if a later file wrapped the bell on top of this one: roll that file back first.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.home_inbox_before_money()') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if coalesce((select prosrc from pg_proc where oid = to_regprocedure('clinic_finance.home_inbox_before_unread_daily()')), '') like '%money_inbox_merge%' then
    drop function clinic_finance.home_inbox_before_unread_daily();
    alter function clinic_finance.home_inbox_before_money() rename to home_inbox_before_unread_daily;
  elsif (select prosrc from pg_proc where oid = 'public.personal_home_inbox()'::regprocedure) like '%money_inbox_merge%' then
    drop function public.personal_home_inbox();
    alter function clinic_finance.home_inbox_before_money() set schema public;
    alter function public.home_inbox_before_money() rename to personal_home_inbox;
    revoke all on function public.personal_home_inbox() from public, anon;
    grant execute on function public.personal_home_inbox() to authenticated;
  else raise exception 'ملف أحدث لفّ الجرس — رجّعه الأول'; end if;
end $$;
drop function clinic_finance.money_inbox_merge(jsonb);
drop function clinic_finance.money_notices_feed();
drop function public.clinic_finance_money_holders(text, jsonb);
drop function clinic_finance.hand_in_open_items();
drop table clinic_finance.hand_in_reminders;
notify pgrst, 'reload schema';
commit;
