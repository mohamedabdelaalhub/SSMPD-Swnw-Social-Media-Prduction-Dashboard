-- Rollback of 20261219370000_inbox_finance_2a.sql — exact: the previous inbox body gets its public name and grants back. Read-only; no data.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_fin2a() set schema public;
alter function public.review_inbox_before_fin2a() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< rollback <<<
commit;
