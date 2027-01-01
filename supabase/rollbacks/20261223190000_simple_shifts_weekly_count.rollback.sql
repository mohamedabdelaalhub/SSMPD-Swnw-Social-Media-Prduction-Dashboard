-- Rollback of 20261223190000_simple_shifts_weekly_count.sql. Refuses once a difference was booked: its entry points at a count row, which must stay.
-- In that case turn the switch off instead; every button of this step then disappears. Unbooked counts are lost, no money row is touched.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.safe_counts') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.safe_counts where status = 'booked') then raise exception 'فيه فروق عدّ اتسجّلت في الحسابات — اقفل الورديات البسيطة بدل ما ترجّع الملف'; end if;
  if (select prosrc from pg_proc where oid = 'public.clinic_finance_main_count(jsonb,text,uuid)'::regprocedure) not like '%main_count_before_weekly%'
     or (select prosrc from pg_proc where oid = 'clinic_finance.money_notices_feed()'::regprocedure) not like '%money_notices_before_safes%' then
    raise exception 'ملف أحدث عدّل الدوال دي — رجّعه الأول'; end if;
end $$;
drop function public.clinic_finance_safes(text, jsonb, uuid);
drop function public.clinic_finance_main_count(jsonb, text, uuid);
alter function clinic_finance.main_count_before_weekly(jsonb, text, uuid) set schema public;
alter function public.main_count_before_weekly(jsonb, text, uuid) rename to clinic_finance_main_count;
revoke all on function public.clinic_finance_main_count(jsonb, text, uuid) from public, anon;
grant execute on function public.clinic_finance_main_count(jsonb, text, uuid) to authenticated;
drop function clinic_finance.money_notices_feed();
alter function clinic_finance.money_notices_before_safes() rename to money_notices_feed;
drop function clinic_finance.safe_counter(boolean, uuid, uuid);
drop function clinic_finance.safes_state();
drop table clinic_finance.safe_counts;
notify pgrst, 'reload schema';
commit;
