-- Money that waits to go back to a patient cannot be spent meanwhile.
-- «إلغاء واسترداد» on a card (20261222110000) sets the money aside until the machine number is typed (cancel_refunds.status awaiting_machine);
-- the free credit (credit_free) leaves it out, and so do the automatic use of credit and every new cancellation. Two older paths still read the
-- raw 2150 balance and could take it: «استخدام رصيد المريض» by hand (credit_apply) and the approval of a separate «استرداد» request.
-- The card was then refunded on the machine and «رقم العملية» was refused («رصيد المريض بقى أقل من المبلغ»).
-- Two exact-anchor patches, no new object, no data touched. Works before or after 20261224340000 (#1792): undo the newer of the two first.
-- Rollback: supabase/rollbacks/20261226030000_reserved_credit.rollback.sql — live dry-run: tests/reserved-credit-live-rollback.sql
begin;
set local lock_timeout = '5s';
-- >>> body >>>
do $$
declare d text; n int; x text[];
  todo constant text[] := array[
    -- «استخدام رصيد المريض» by hand reads the same number the automatic one reads: the balance less what waits to go back to the patient
    array['clinic_reception.payment_operation(uuid,text,jsonb,uuid)', $a$credit:=-clinic_reception.balance(p_workspace,'2150','patient_id',i.patient_id::text);$a$,
      $b$credit:=clinic_reception.credit_free(p_workspace,i.patient_id);
  if amount>credit and amount<=-clinic_reception.balance(p_workspace,'2150','patient_id',i.patient_id::text) then raise exception 'المتاح من رصيد المريض % ج.م بس — الباقي محجوز لاسترداد لسه ما خلصش',to_char(credit,'FM999999990.00') using hint='credit_reserved';end if;$b$],
    -- approving a separate «استرداد» request does not take the money that waits for the machine number of «إلغاء واسترداد»
    array['clinic_reception.financial_review_operation(uuid,jsonb,uuid)', $a$raise exception 'الاسترداد يتجاوز الإيصال أو الرصيد المستحق للمريض';end if;$a$,
      $b$raise exception 'الاسترداد يتجاوز الإيصال أو الرصيد المستحق للمريض';end if;
  if v_amount> -clinic_reception.balance(p_workspace,'2150','patient_id',patient::text)-coalesce((select sum(w.amount) from clinic_reception.cancel_refunds w where w.workspace_id=p_workspace and w.patient_id=patient and w.status='awaiting_machine'),0) then raise exception 'الفلوس دي محجوزة لـ«إلغاء واسترداد» مستني رقم عملية الماكينة — خلّصه أو سيبها رصيد الأول' using hint='credit_reserved';end if;$b$]];
begin
  if to_regprocedure('clinic_reception.credit_free_before_cancel_refund(uuid,uuid)') is null then raise exception 'ناقص: 20261222110000 — طبّق الملفات الأقدم الأول'; end if;
  foreach x slice 1 in array todo loop
    d := pg_get_functiondef(x[1]::regprocedure);
    if position('credit_reserved' in d) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    n := (length(d) - length(replace(d, x[2], ''))) / length(x[2]);
    if n <> 1 then raise exception 'نقطة الربط في % موجودة % مرة بدل واحدة', x[1], n; end if;
    execute replace(d, x[2], x[3]);
  end loop;
end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
