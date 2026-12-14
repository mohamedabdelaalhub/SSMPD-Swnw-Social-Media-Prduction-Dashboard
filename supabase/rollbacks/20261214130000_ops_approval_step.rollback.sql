-- Exact rollback of 20261214130000_ops_approval_step: the financial review goes back to its previous body, the trigger / RPC / helpers go,
-- the four request columns and the approvers table go (a request decided by ops keeps its status / review note).
begin;
set local lock_timeout = '5s';
drop function if exists public.clinic_reception_ops_approval(uuid, text, jsonb);
drop function public.clinic_review_inbox();
alter function clinic_reception.review_inbox_before_ops() set schema public;
alter function public.review_inbox_before_ops() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function clinic_reception.review_operation(uuid, jsonb, uuid);
alter function clinic_reception.review_operation_before_ops(uuid, jsonb, uuid) rename to review_operation;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;
drop trigger if exists trg_ops_on_request on clinic_reception.requests;
drop function if exists clinic_reception.ops_on_request();
drop function if exists clinic_reception.ops_approver(uuid);
drop function if exists clinic_reception.ops_needed(text, jsonb);
alter table clinic_reception.requests drop column if exists ops_note, drop column if exists ops_at, drop column if exists ops_by, drop column if exists ops_status;
drop table if exists clinic_reception.ops_approvers;
notify pgrst, 'reload schema';
commit;
