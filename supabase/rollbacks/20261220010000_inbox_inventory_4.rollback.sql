-- Rollback of 20261220010000_inbox_inventory_4.sql — exact: the previous inbox body gets its public name and grants back, the helpers go.
-- Read-only; no data.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
drop function public.clinic_review_inbox();
drop function clinic_finance.inbox4_block(text, uuid);
drop function clinic_finance.inbox4_fresh_stock(uuid, uuid);
alter function clinic_finance.review_inbox_before_inv4() set schema public;
alter function public.review_inbox_before_inv4() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< rollback <<<
commit;
