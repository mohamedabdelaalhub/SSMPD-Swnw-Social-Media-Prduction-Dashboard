-- Exact way back of 20270104307000_lowered_receipt_after_finish.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', array['fad741bfa890f21aa9f60c605785aee5'], array['d1eeb8864b176dfe6285f4d70179f40e']),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', array['2bb7f07e948c6f7e1ea5fbdcfe6d1e1c'], array['994b8d52792752e021154cf4e42e90c1']),
    ('clinic_reception.receipt_amount_fix_check()', array['3edf33b3755086fd0c9e1ff7920846fa'], array['ff014ff03960d6eaca419ef88204c702'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', $q$      -- lowered: what is still free of this receipt comes off the patient's credit, the rest is owed again (20270104307000)
      if unpaid > 0 and credit = 0 then
        select least(unpaid, z.free) into v from clinic_reception.receipt_lowers(pay.id) z; credit := -v; unpaid := unpaid - v;
      end if;
      lines := jsonb_build_array(
        jsonb_build_object('key', 'receipt', 'label', 'الإيصال', 'before', pay.amount, 'after', amt),$q$,
     $q$      lines := jsonb_build_array(
        jsonb_build_object('key', 'receipt', 'label', 'الإيصال', 'before', pay.amount, 'after', amt),$q$),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', $q$perform clinic_reception.post(p_workspace, 'receipt_amount_fix_ar', gen_random_uuid(), 'تصحيح مبلغ إيصال — المبلغ يرجع مطلوب على المريض', '1122', account, take, dims || jsonb_build_object('invoice_id', a.invoice_id, 'allocation_id', a.id));
      rest := rest - take;
    end loop;
    -- 3) then what the patient's credit paid out of this receipt («إنهاء الزيارة» used it), newest first: owed again on the visit (20270104307000)
    for a in select l.id, l.invoice_id, l.amount total, least(u.amount, greatest(0, u.amount + least(0, clinic_reception.due(i.id)))) amount, i.patient_id
               from clinic_reception.credit_uses u join clinic_reception.allocations l on l.id = u.allocation_id join clinic_reception.invoices i on i.id = l.invoice_id and i.package_id is null
              where u.payment_id = p.id order by u.created_at desc, l.created_at desc, l.id desc for update of l, i loop
      exit when rest <= 0;
      take := least(rest, a.amount); continue when take <= 0;
      if take = a.total then delete from clinic_reception.allocations where id = a.id;   -- its credit_uses go with it
      else
        update clinic_reception.allocations set amount = amount - take where id = a.id;
        delete from clinic_reception.credit_uses where allocation_id = a.id and payment_id = p.id and amount = take;
        if not found then update clinic_reception.credit_uses set amount = amount - take where allocation_id = a.id and payment_id = p.id; end if;
      end if;
      update clinic_reception.payments set credit_amount = credit_amount - take where id = p.id;
      perform clinic_reception.post(p_workspace, 'receipt_amount_fix_ar', gen_random_uuid(), 'تصحيح مبلغ إيصال — المبلغ يرجع مطلوب على المريض', '1122', account, take, dims || jsonb_build_object('invoice_id', a.invoice_id, 'allocation_id', a.id));
      rest := rest - take;
    end loop;
$q$,
     $q$perform clinic_reception.post(p_workspace, 'receipt_amount_fix_ar', a.id, 'تصحيح مبلغ إيصال — المبلغ يرجع مطلوب على المريض', '1122', account, take, dims || jsonb_build_object('invoice_id', a.invoice_id));
      rest := rest - take;
    end loop;
$q$),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', $q$    select least(diff, z.free) into from_credit from clinic_reception.receipt_lowers(p.id) z;
$q$,
     $q$    from_credit := least(diff, p.credit_amount, greatest(-clinic_reception.balance(p_workspace, '2150', 'patient_id', p.patient_id::text), 0));
$q$),
    ('clinic_reception.receipt_amount_fix_check()', $q$    select z.direct + z.used, z.free into alloc, credit_left from clinic_reception.receipt_lowers(p.id) z;
$q$,
     $q$    select coalesce(sum(amount), 0) into alloc from clinic_reception.allocations where payment_id = p.id and source = 'payment';
    credit_left := least(p.credit_amount, greatest(-clinic_reception.balance(new.workspace_id, '2150', 'patient_id', p.patient_id::text), 0));
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_reception.receipt_lowers(uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
