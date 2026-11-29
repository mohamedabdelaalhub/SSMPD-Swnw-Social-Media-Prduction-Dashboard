-- Rollback for 20261129240000_finance_only_money_approvals.sql: restores the previous review chain (workspace 'review' rule again).
begin;
do $$ begin
  if to_regprocedure('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)') is null then raise exception 'مش متطبق'; end if;
end $$;
drop function clinic_reception.review_operation(uuid, jsonb, uuid);
alter function clinic_reception.review_operation_before_finance_only(uuid, jsonb, uuid) rename to review_operation;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;
drop function if exists clinic_reception.money_request_kind(text);
notify pgrst, 'reload schema';
commit;
