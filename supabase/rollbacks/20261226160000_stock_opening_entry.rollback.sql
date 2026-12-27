-- rollback of 20261226160000_stock_opening_entry. Refused once an opening was approved: its entry is in the books.
begin;
set local lock_timeout = '5s';

-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_finance.stock_openings') is null then raise exception 'مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.stock_openings where status = 'approved') then raise exception 'رصيد المخزون الافتتاحي متسجّل في الدفتر. الرجوع عن الملف ده ممنوع'; end if;
end $$;
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_stock_opening() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.clinic_finance_stock_opening(text, jsonb, uuid);
drop function clinic_finance.stock_opening_elsewhere();
drop function clinic_finance.stock_opening_waiting();
drop table clinic_finance.stock_opening_moves;
drop table clinic_finance.stock_openings;
-- <<< rollback <<<

notify pgrst, 'reload schema';
commit;
