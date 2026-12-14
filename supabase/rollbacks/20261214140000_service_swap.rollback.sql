-- Exact rollback of 20261214140000_service_swap. Refused once a swap request exists (its void postings and the re-opened visit are
-- real history — cancel it through the accounts instead). Otherwise: the review goes back to its previous body, the kind / money kind /
-- ops kinds are restored from the saved definitions, and everything this file added is dropped.
begin;
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from clinic_reception.requests where kind = 'service_swap') then
    raise exception 'فيه طلبات «تبديل خدمة» اتعملت — الرجوع ممنوع'; end if;
end $$;
drop function if exists public.clinic_reception_service_swap(uuid, text, jsonb);
drop function public.clinic_review_inbox();
alter function clinic_reception.review_inbox_before_swap() set schema public;
alter function public.review_inbox_before_swap() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop trigger if exists trg_service_swap_on_execute on clinic_reception.orders;
drop function if exists clinic_reception.service_swap_on_execute();
drop function clinic_reception.review_operation(uuid, jsonb, uuid);
alter function clinic_reception.review_operation_before_swap(uuid, jsonb, uuid) rename to review_operation;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;
do $$ declare d text; begin
  select def into d from clinic_reception.service_swap_saved_defs where sig = 'clinic_reception.money_request_kind(text)'; execute d;
  select def into d from clinic_reception.service_swap_saved_defs where sig = 'clinic_reception.ops_needed(text,jsonb)'; execute d;
  select def into d from clinic_reception.service_swap_saved_defs where sig = 'constraint:requests_kind_check';
  execute 'alter table clinic_reception.requests drop constraint requests_kind_check';
  execute 'alter table clinic_reception.requests add constraint requests_kind_check ' || d;
end $$;
drop table if exists clinic_reception.service_swaps;
drop table if exists clinic_reception.service_swap_saved_defs;
notify pgrst, 'reload schema';
commit;
