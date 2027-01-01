-- Rollback of 20261226030000_reserved_credit: the two functions as they were.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$
declare d text; n int; x text[]; late boolean := false;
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
  -- #1792 keeps a copy of these functions: when it was applied after this file its copy has these lines, and its own rollback would bring them back
  if to_regclass('clinic_reception.own_invoice_saved_defs') is not null then
    execute 'select exists (select 1 from clinic_reception.own_invoice_saved_defs where position(''credit_reserved'' in def) > 0)' into late;
    if late then raise exception 'ارجع عن 20261224340000 الأول'; end if;
  end if;
  foreach x slice 1 in array todo loop
    d := pg_get_functiondef(x[1]::regprocedure);
    n := (length(d) - length(replace(d, x[3], ''))) / length(x[3]);
    if n <> 1 then raise exception 'الملف مش متطبق على % (% مرة)', x[1], n; end if;
    execute replace(d, x[3], x[2]);
  end loop;
end $$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
