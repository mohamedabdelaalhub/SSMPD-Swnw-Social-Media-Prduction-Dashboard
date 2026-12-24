-- Rollback of 20261224190000_owner_safe_level.sql. Refused once a safe was levelled: its entries point at these rows.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.safe_levels') is null then raise exception 'الملف مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.safe_levels) then raise exception 'فيه تظبيط اتسجل — الرجوع ممنوع'; end if;
end $$;
drop function public.clinic_finance_owner_safe_level(text, jsonb, uuid);
drop function clinic_finance.safe_level_cases(uuid);
drop function clinic_finance.safe_level_account_ok(text);
drop table clinic_finance.safe_level_moves;
drop table clinic_finance.safe_levels;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
