-- Exact rollback of 20261214160000_prepay_refund_quick: the saved financial_review_operation and cash_line_guard bodies, and the new
-- objects dropped. Refused while a quick refund exists (its request + ledger rows stay; decide them first — nothing here deletes money rows).
begin;
set local lock_timeout = '5s';
do $$
declare d text;
begin
  if to_regclass('clinic_reception.prepay_quick_saved_defs') is null then raise exception 'الملف 20261214160000 مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.prepay_quick_refunds) then raise exception 'فيه استرداد مقدّم سريع متسجّل؛ مينفعش ترجع من غير قرار'; end if;
  select def into d from clinic_reception.prepay_quick_saved_defs where sig = 'clinic_reception.financial_review_operation(uuid,jsonb,uuid)';
  if d is null then raise exception 'النسخة المحفوظة مش موجودة'; end if;
  execute d;
  select def into d from clinic_reception.prepay_quick_saved_defs where sig = 'clinic_finance.cash_line_guard()';
  if d is null then raise exception 'النسخة المحفوظة مش موجودة'; end if;
  execute d;
end $$;
revoke all on function clinic_reception.financial_review_operation(uuid, jsonb, uuid) from public, anon, authenticated;
revoke all on function clinic_finance.cash_line_guard() from public, anon, authenticated;
drop function public.clinic_reception_prepay(uuid, text, jsonb, uuid);
drop function clinic_reception.unpaid_exempt(uuid);
drop function clinic_reception.prepay_left(uuid);
drop function clinic_reception.prepay_before_service(uuid);
drop function clinic_reception.prepay_quick_drawer_ok(uuid, uuid, numeric);
drop function clinic_reception.prepay_quick_ok(uuid);
drop table clinic_reception.prepay_quick_refunds;
drop table clinic_reception.prepay_quick_saved_defs;
notify pgrst, 'reload schema';
commit;
