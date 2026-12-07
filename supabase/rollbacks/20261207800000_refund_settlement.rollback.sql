-- Rollback of 20261207800000_refund_settlement.sql («تسوية استرداد اتدفع خلاص» + «الأتعاب على مين؟» + doctor debts on «حساب الطبيب»).
-- Puts back the previous clinic_reception.review_operation (saved as review_operation_before_refund_settlement), the saved bodies of
-- clinic_finance.cash_line_guard() and clinic_reception.financial_review_operation(), and drops what the file added.
-- Refused while an APPROVED settlement exists (its postings — money out, custody 2135, doctor debt 1194 — are real books; reverse them
-- through the accounts first). Pending ones are rejected first so no credit-note request is left half-linked.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.refund_settlements') is null then raise exception 'الملف ده مش متطبق'; end if;
  if exists (select 1 from clinic_reception.refund_settlements where status = 'approved') then
    raise exception 'فيه تسويات استرداد اتعتمدت واتسجلت في الحسابات — اعكسها من الحسابات الأول'; end if;
end $$;
update clinic_reception.requests q set status = 'rejected', review_note = coalesce(q.review_note, 'رجوع تحديث تسوية الاسترداد')
  where q.status = 'pending' and q.id in (select request_id from clinic_reception.refund_settlements);

drop function public.clinic_reception_refund_settlement(uuid, text, jsonb, uuid);
drop function public.clinic_reception_doctor_debts(uuid, uuid);
drop function clinic_finance.doctor_debts(text);
drop function clinic_reception.review_operation(uuid, jsonb, uuid);
alter function clinic_reception.review_operation_before_refund_settlement(uuid, jsonb, uuid) rename to review_operation;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;

do $$ begin
  execute (select def from clinic_reception.refund_settlement_saved_defs where name = 'cash_line_guard');
  execute (select def from clinic_reception.refund_settlement_saved_defs where name = 'financial_review_operation');
end $$;

drop function clinic_reception.refund_settlement_apply(uuid, uuid);
drop function clinic_reception.refund_settlement_row(clinic_reception.refund_settlements);
drop function clinic_reception.refund_settlement_quote(uuid, jsonb);
drop function clinic_reception.refund_drawer_ok(uuid, uuid, numeric);
drop function clinic_reception.refund_channel_label(text, text);
drop function clinic_reception.refund_reason_label(text);
drop function clinic_reception.refund_rx(uuid);
drop table clinic_reception.refund_settlements;
drop table clinic_reception.refund_settlement_saved_defs;
notify pgrst, 'reload schema';
commit;
