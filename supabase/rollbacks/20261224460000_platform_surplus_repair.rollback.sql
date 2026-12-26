-- rollback of 20261224460000_platform_surplus_repair. Refused once a repair was approved: its entries are in the books.
begin;
set local lock_timeout = '5s';

-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_finance.platform_repairs') is null then raise exception 'مش متطبّق'; end if;
  -- an approved repair is in the books and lowers what its case may settle: it cannot be forgotten
  if exists (select 1 from clinic_finance.platform_repairs where status = 'approved') then raise exception 'فيه رجوع فلوس منصات متسجّل في الدفتر. الرجوع عن الملف ده ممنوع'; end if;
end $$;
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_platform_repair() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.clinic_finance_platform_repair(text, jsonb, uuid);
drop trigger platform_repair_receive_guard on clinic_finance.platform_handovers;
drop function clinic_finance.platform_repair_receive_guard();
drop trigger platform_repair_case_guard on clinic_finance.cash_cases;
drop function clinic_finance.platform_repair_case_guard();
drop function clinic_finance.platform_repair_block(uuid, uuid, uuid);
drop function clinic_finance.platform_repair_plan(uuid, uuid);
drop function clinic_finance.case_settle_amount(uuid);
alter function clinic_finance.case_settle_amount_before_repair(uuid) rename to case_settle_amount;
drop table clinic_finance.platform_repairs;
-- <<< rollback <<<

notify pgrst, 'reload schema';
commit;
