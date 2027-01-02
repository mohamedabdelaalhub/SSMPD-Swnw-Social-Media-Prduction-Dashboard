-- A receipt whose amount is corrected UPWARDS by the accounts settles the visit first, as the cashier's own correction already does.
-- The rule in the guide: «الزيادة بتتحسب الأول من الباقي على الزيارة، واللي يفضل يبقى رصيد للمريض». public.clinic_reception_self_fix follows it; the approval of an accounts' request
--   (receipt_amount_fix) did not: the whole difference went to the patient's credit, the invoice stayed owed, and the doctor's fee stayed held as if the patient had not paid.
-- Now: the same steps in the approval. The difference goes on the invoices this very receipt pays, oldest first, up to what is still due
--   (receipt_amount_fix_due, account of the method → 1122); what is left is the patient's credit, as before.
-- Unchanged: who asks and who approves, the checks, a correction downwards, a receipt that pays no invoice (all credit), the cashier's own correction.
-- One branch of clinic_reception.review_operation_before_finance_only and one line of the preview (clinic_reception.correction_impact), patched on exact anchors. Past approvals are not touched.
-- Rollback: supabase/rollbacks/20270104301000_raised_receipt_settles.rollback.sql — live test: tests/desk-fix-raised-receipt-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', array['fce5d1cdf81e11f192253004728ccfc6'], array['db4fe5342f6404a15e5f0786f0f0dea4']),
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', array['3a657b5f253656d967d4bb1368b34925'], array['5702742deaed73a4c47332e276e52629'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', $q$  else
    perform clinic_reception.post(p_workspace, 'receipt_amount_fix', r.id, 'تصحيح مبلغ إيصال — المريض دفع أكتر من المكتوب (رصيد للمريض)', account, '2150', -diff, dims);
    update clinic_reception.payments set credit_amount = credit_amount - diff where id = p.id;
  end if;$q$,
     $q$  else
    -- what the visit still owes first, on the invoices this receipt pays (as clinic_reception_self_fix); the rest is the patient's credit (20270104301000)
    rest := -diff;
    for a in select i.id, i.patient_id, clinic_reception.due(i.id) due from clinic_reception.invoices i
              where i.workspace_id = p_workspace and i.package_id is null
                and i.id in (select x.invoice_id from clinic_reception.allocations x where x.payment_id = p.id and x.source = 'payment') order by i.created_at, i.id for update of i loop
      exit when rest <= 0;
      take := least(rest, a.due);
      if take > 0 then
        insert into clinic_reception.allocations(workspace_id, invoice_id, payment_id, source, amount) values (p_workspace, a.id, p.id, 'payment', take) returning id into refund_id;
        perform clinic_reception.post(p_workspace, 'receipt_amount_fix_due', refund_id, 'تصحيح مبلغ إيصال — باقي الزيارة اتدفع', account, '1122', take, dims || jsonb_build_object('invoice_id', a.id, 'patient_id', a.patient_id));
        rest := rest - take;
      end if;
    end loop;
    if rest > 0 then
      perform clinic_reception.post(p_workspace, 'receipt_amount_fix', r.id, 'تصحيح مبلغ إيصال — المريض دفع أكتر من المكتوب (رصيد للمريض)', account, '2150', rest, dims);
      update clinic_reception.payments set credit_amount = credit_amount + rest where id = p.id;
    end if;
  end if;$q$),
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', $q$credit := greatest(amt - pay.amount, 0); unpaid := greatest(pay.amount - amt, 0);$q$,
     $q$credit := greatest(amt - pay.amount, 0); unpaid := greatest(pay.amount - amt, 0);
      -- raised: what the visit still owes is settled first (a minus on «باقي على الزيارة»), the rest is credit (20270104301000)
      if credit > 0 then
        unpaid := -least(credit, coalesce((select sum(greatest(clinic_reception.due(nv.id), 0)) from clinic_reception.invoices nv where nv.workspace_id = p_workspace and nv.package_id is null
                    and nv.id in (select al.invoice_id from clinic_reception.allocations al where al.payment_id = pay.id and al.source = 'payment')), 0));
        credit := credit + unpaid;
      end if;$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
