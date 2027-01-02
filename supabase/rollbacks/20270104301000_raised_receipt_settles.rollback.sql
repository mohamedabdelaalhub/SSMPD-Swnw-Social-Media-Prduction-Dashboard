-- Exact way back of 20270104301000_raised_receipt_settles.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_reception_self_fix(uuid,text,jsonb,uuid)', array['842727cca8cf36d63388c4e0d1cf3547'], array['947da5ed8d698a60b04d10a2027cc631']),
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', array['d1eeb8864b176dfe6285f4d70179f40e'], array['3a657b5f253656d967d4bb1368b34925']),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', array['994b8d52792752e021154cf4e42e90c1'], array['fce5d1cdf81e11f192253004728ccfc6'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.clinic_reception_self_fix(uuid,text,jsonb,uuid)', $q$from clinic_reception.receipt_owes(pay.id) w_ join clinic_reception.invoices i on i.id = w_.invoice_id order by w_.turn for update of i loop$q$,
     $q$from clinic_reception.invoices i
                where i.workspace_id = p_workspace and i.package_id is null
                  and i.id in (select a.invoice_id from clinic_reception.allocations a where a.payment_id = pay.id and a.source = 'payment') order by i.created_at, i.id for update of i loop$q$),
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', $q$credit := greatest(amt - pay.amount, 0); unpaid := greatest(pay.amount - amt, 0);
      -- raised: what the visit still owes is settled first (a minus on «باقي على الزيارة»), the rest is credit (20270104301000)
      if credit > 0 then
        unpaid := -least(credit, coalesce((select sum(clinic_reception.due(q.invoice_id)) from clinic_reception.receipt_owes(pay.id) q), 0));
        credit := credit + unpaid;
      end if;$q$,
     $q$credit := greatest(amt - pay.amount, 0); unpaid := greatest(pay.amount - amt, 0);$q$),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', $q$  else
    -- what the visit still owes first, one list for the accounts and the cashier (receipt_owes); the rest is the patient's credit (20270104301000)
    rest := -diff;
    for a in select i.id, i.patient_id, clinic_reception.due(i.id) due from clinic_reception.receipt_owes(p.id) q join clinic_reception.invoices i on i.id = q.invoice_id order by q.turn for update of i loop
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
  end if;$q$,
     $q$  else
    perform clinic_reception.post(p_workspace, 'receipt_amount_fix', r.id, 'تصحيح مبلغ إيصال — المريض دفع أكتر من المكتوب (رصيد للمريض)', account, '2150', -diff, dims);
    update clinic_reception.payments set credit_amount = credit_amount - diff where id = p.id;
  end if;$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_reception.receipt_owes(uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
