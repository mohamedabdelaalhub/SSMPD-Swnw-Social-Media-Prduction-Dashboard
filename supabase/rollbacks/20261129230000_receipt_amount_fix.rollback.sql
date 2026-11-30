-- Rollback for 20261129230000_receipt_amount_fix.sql. Refuses if a «تصحيح مبلغ إيصال» request already exists (its postings stay;
-- remove the kind only after the accounts decided what to do with them).
begin;
do $$ begin
  if to_regprocedure('clinic_reception.review_operation_before_amount_fix(uuid,jsonb,uuid)') is null then raise exception 'مش متطبق'; end if;
  if exists(select 1 from clinic_reception.requests where kind = 'receipt_amount_fix') then raise exception 'فيه طلبات «تصحيح مبلغ إيصال» — مينفعش تشيل النوع'; end if;
end $$;
drop function if exists public.clinic_reception_receipt_fix_context(uuid, uuid);
drop function clinic_reception.review_operation(uuid, jsonb, uuid);
alter function clinic_reception.review_operation_before_amount_fix(uuid, jsonb, uuid) rename to review_operation;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;
drop trigger if exists trg_receipt_amount_fix_check on clinic_reception.requests;
drop function if exists clinic_reception.receipt_amount_fix_check();
drop trigger if exists trg_credit_note_refund_check on clinic_reception.requests;
drop function if exists clinic_reception.credit_note_refund_check();
do $$ declare d text; begin
  select def into d from clinic_reception.receipt_fix_saved_defs where sig = 'public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)';
  if d is not null then execute d; end if;
  select def into d from clinic_reception.receipt_fix_saved_defs where sig = 'clinic_finance.cash_line_guard()';
  if d is not null then execute d; end if;
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_reception.requests'::regclass and conname = 'requests_kind_check';
  if position('receipt_amount_fix' in d) > 0 then
    execute 'alter table clinic_reception.requests drop constraint requests_kind_check';
    execute 'alter table clinic_reception.requests add constraint requests_kind_check ' || replace(d, ', ''receipt_amount_fix''::text', '');
  end if;
end $$;
drop table if exists clinic_reception.receipt_fix_saved_defs;
drop function if exists clinic_finance.receipt_fix_ok(uuid, uuid, numeric);
drop function if exists clinic_reception.shift_can_pay(uuid);
notify pgrst, 'reload schema';
commit;
