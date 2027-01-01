-- Rollback of 20261222110000_cancel_refund.sql («إلغاء واسترداد»). Refuses while an operation is recorded: the money rows stay explained.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.cancel_refunds') is null or to_regprocedure('clinic_finance.review_inbox_before_cancel_refund()') is null then
    raise exception 'ملف «إلغاء واسترداد» (20261222110000) مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.cancel_refunds) then raise exception 'فيه عمليات إلغاء واسترداد متسجلة — مينفعش الرجوع'; end if;
end $$;
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_cancel_refund() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.clinic_finance_cancel_refund_review(uuid, text);
drop function public.clinic_reception_cancel_refund(uuid, text, jsonb, uuid);
drop function clinic_reception.cancel_refund_access(uuid);
drop trigger trg_cancel_refund_after_review on clinic_reception.requests;
drop trigger trg_arrival_void_alert on clinic_reception.arrival_voids;
do $$ begin
  execute (select def from clinic_reception.cancel_refund_saved where name = 'cash_line_guard');
  execute (select def from clinic_reception.cancel_refund_saved where name = 'arrival_void_state');
end $$;
drop function clinic_reception.credit_free(uuid, uuid);
alter function clinic_reception.credit_free_before_cancel_refund(uuid, uuid) rename to credit_free;
revoke all on function clinic_reception.credit_free(uuid, uuid) from public, anon, authenticated;
drop function clinic_reception.cancel_refund_after_review();
drop function clinic_reception.arrival_void_alert();
drop function clinic_reception.cancel_refund_apply(uuid, uuid, text, text);
drop function clinic_reception.cancel_refund_legs(uuid, uuid, uuid, uuid, text, numeric, boolean);
drop function clinic_reception.cancel_refund_state(uuid, uuid, uuid, uuid[]);
drop function clinic_reception.cancel_refund_receipts(uuid, uuid, uuid, uuid);
drop function clinic_reception.cancel_refund_json(clinic_reception.cancel_refunds);
drop function clinic_reception.shift_returns_alert(uuid, uuid, numeric);
drop function clinic_reception.shift_returns(uuid, uuid, uuid);
drop function clinic_reception.cancel_refund_drawer_ok(uuid, uuid, numeric);
drop table clinic_reception.cancel_refunds;
drop table clinic_reception.cancel_refund_saved;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
