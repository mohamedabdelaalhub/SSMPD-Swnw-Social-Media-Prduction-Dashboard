-- Exact rollback of 20261220110000_store_transfer_simple.sql: the inbox, create / review / receive back to their saved bodies (same names, same
-- grants), the new functions and the «تم استلام النقل» table gone, receiver_id NOT NULL again (a transfer made without a named receiver gets the
-- person who received it, or else the requester — as the old screen would have named one). Stock, movements and transfers stay as they are.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.inventory_review_transfer_before_simple(uuid,text,boolean,text)') is null then raise exception 'الملف مش متطبق'; end if;
end $$;
-- >>> rollback >>>
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_xfer() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon, service_role;
grant execute on function public.clinic_review_inbox() to authenticated;
grant execute on function public.clinic_review_inbox() to service_role;
drop function clinic_finance.xfer_final(text, text);
drop function clinic_finance.xfer_short(uuid);

drop function public.inventory_transfer_dismiss(uuid);
drop function public.inventory_transfers_list(uuid);
drop function public.inventory_transfer_stock(uuid);
drop function public.inventory_confirm_transfer(uuid, jsonb, text);

drop function public.inventory_receive_transfer(uuid, jsonb, text);
alter function public.inventory_receive_transfer_before_simple(uuid, jsonb, text) rename to inventory_receive_transfer;
revoke all on function public.inventory_receive_transfer(uuid, jsonb, text) from public, anon, service_role;
grant execute on function public.inventory_receive_transfer(uuid, jsonb, text) to authenticated;
grant execute on function public.inventory_receive_transfer(uuid, jsonb, text) to service_role;

drop function public.inventory_review_transfer(uuid, text, boolean, text);
alter function public.inventory_review_transfer_before_simple(uuid, text, boolean, text) rename to inventory_review_transfer;
revoke all on function public.inventory_review_transfer(uuid, text, boolean, text) from public, anon, service_role;
grant execute on function public.inventory_review_transfer(uuid, text, boolean, text) to authenticated;
grant execute on function public.inventory_review_transfer(uuid, text, boolean, text) to service_role;

drop function public.inventory_create_transfer(uuid, uuid, uuid, jsonb, text);
alter function public.inventory_create_transfer_before_simple(uuid, uuid, uuid, jsonb, text) rename to inventory_create_transfer;
revoke all on function public.inventory_create_transfer(uuid, uuid, uuid, jsonb, text) from public, anon, service_role;
grant execute on function public.inventory_create_transfer(uuid, uuid, uuid, jsonb, text) to authenticated;
grant execute on function public.inventory_create_transfer(uuid, uuid, uuid, jsonb, text) to service_role;

drop function public.inventory_transfer_auto_dispatch(uuid);
drop function public.inventory_transfer_my_lane(uuid);
drop function public.inventory_transfer_approvals_done(uuid);
drop function public.inventory_transfer_keeper_maker(uuid);
drop function public.inventory_transfer_cross_branch(uuid);
drop table public.inventory_transfer_seen;

update public.inventory_transfers set receiver_id = coalesce(received_by, requested_by) where receiver_id is null;
alter table public.inventory_transfers alter column receiver_id set not null;
-- <<< rollback <<<
commit;
