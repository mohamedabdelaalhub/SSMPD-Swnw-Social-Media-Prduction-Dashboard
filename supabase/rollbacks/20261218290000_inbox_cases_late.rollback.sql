-- Rollback of 20261218290000_inbox_cases_late.sql — exact: the previous inbox body gets its public name and grants back; the decide RPC
-- is dropped (it wrote only through the existing case RPCs; their rows / audit stay as real history).
begin;
set local lock_timeout = '5s';
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_cases() set schema public;
alter function public.review_inbox_before_cases() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.clinic_finance_case_decide(uuid, text, text, uuid, uuid);
commit;
