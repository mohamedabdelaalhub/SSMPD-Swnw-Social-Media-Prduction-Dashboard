-- Rollback of 20261220020000_inbox_hr_5a.sql — exact: the previous inbox body gets its public name and grants back, the helper goes.
-- Read-only; no data.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
drop function public.clinic_review_inbox();
drop function clinic_finance.inbox5a_block(text, uuid);
alter function clinic_finance.review_inbox_before_hr5a() set schema public;
alter function public.review_inbox_before_hr5a() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< rollback <<<
commit;
