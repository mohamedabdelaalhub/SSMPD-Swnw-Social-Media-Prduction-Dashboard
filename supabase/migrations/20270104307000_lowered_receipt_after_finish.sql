-- A receipt typed too high can be corrected DOWNWARDS also when its money was taken before «إنهاء» and the finish has used it.
-- Before: such money pays the invoice through the patient's credit. The correction looked only for invoices paid directly, so it was refused («الفرق أكبر من اللي ينفع يرجع من الإيصال ده»). With
--   «التسجيل عند إنهاء الزيارة» on this is the everyday receipt. Two more faults of the same step: it could take the free credit of ANOTHER receipt of the patient, and a second correction of
--   the same receipt met its own first entry.
-- Now the difference comes back in this order (clinic_reception.receipt_lowers, one answer for the request and for the approval):
--   1) what is still free of THIS receipt (never more than the patient's credit in the books);  2) the invoices it pays directly, newest first, as before;
--   3) the invoices it pays through the credit, newest first: that part is owed again on the visit (receipt_amount_fix_ar: 1122 → the account of the receipt).
-- The drawer goes down once, by the difference. The patient's credit never goes below zero, and money of another receipt is not touched. What was given back on an invoice (credit note) comes off his credit first.
-- The preview says how much comes off the patient's credit and how much is owed again.
-- Unchanged: the accounts ask and another person of the finance side approves, never the one who asked; the shift of a cash or card receipt must still be open; a receipt with a refund on it, a
--   receipt of a package, a correction upwards (20270104301000), the cashier's own correction (a decrease still needs the accounts). Past corrections are not touched.
-- Needs 20270104301000.
-- Rollback: supabase/rollbacks/20270104307000_lowered_receipt_after_finish.rollback.sql — live test: tests/desk-fix-lowered-receipt-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
-- how much a receipt can be lowered by: free = not used yet, direct = on invoices it pays itself, used = on invoices it pays through the patient's credit
create function clinic_reception.receipt_lowers(p_payment uuid, out free numeric, out direct numeric, out used numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, least(p.credit_amount, coalesce(clinic_reception.payment_refundable(p.id), clinic_reception.payment_left(p.id)), -clinic_reception.balance(p.workspace_id, '2150', 'patient_id', p.patient_id::text))),
         coalesce((select sum(a.amount) from clinic_reception.allocations a where a.payment_id = p.id and a.source = 'payment'), 0),
         coalesce((select sum(greatest(0, u.amount + least(0, clinic_reception.due(i.id)))) from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id
                     join clinic_reception.invoices i on i.id = a.invoice_id and i.package_id is null where u.payment_id = p.id), 0)
    from clinic_reception.payments p where p.id = p_payment $$;
revoke all on function clinic_reception.receipt_lowers(uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_reception.receipt_lowers(uuid) from service_role; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.receipt_amount_fix_check()', array['ff014ff03960d6eaca419ef88204c702'], array['3edf33b3755086fd0c9e1ff7920846fa']),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', array['994b8d52792752e021154cf4e42e90c1'], array['2bb7f07e948c6f7e1ea5fbdcfe6d1e1c']),
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', array['d1eeb8864b176dfe6285f4d70179f40e'], array['fad741bfa890f21aa9f60c605785aee5'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.receipt_amount_fix_check()', $q$    select coalesce(sum(amount), 0) into alloc from clinic_reception.allocations where payment_id = p.id and source = 'payment';
    credit_left := least(p.credit_amount, greatest(-clinic_reception.balance(new.workspace_id, '2150', 'patient_id', p.patient_id::text), 0));
$q$,
     $q$    select z.direct + z.used, z.free into alloc, credit_left from clinic_reception.receipt_lowers(p.id) z;
$q$),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', $q$    from_credit := least(diff, p.credit_amount, greatest(-clinic_reception.balance(p_workspace, '2150', 'patient_id', p.patient_id::text), 0));
$q$,
     $q$    select least(diff, z.free) into from_credit from clinic_reception.receipt_lowers(p.id) z;
$q$),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', $q$perform clinic_reception.post(p_workspace, 'receipt_amount_fix_ar', a.id, 'تصحيح مبلغ إيصال — المبلغ يرجع مطلوب على المريض', '1122', account, take, dims || jsonb_build_object('invoice_id', a.invoice_id));
      rest := rest - take;
    end loop;
$q$,
     $q$perform clinic_reception.post(p_workspace, 'receipt_amount_fix_ar', gen_random_uuid(), 'تصحيح مبلغ إيصال — المبلغ يرجع مطلوب على المريض', '1122', account, take, dims || jsonb_build_object('invoice_id', a.invoice_id, 'allocation_id', a.id));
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
$q$),
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', $q$      lines := jsonb_build_array(
        jsonb_build_object('key', 'receipt', 'label', 'الإيصال', 'before', pay.amount, 'after', amt),$q$,
     $q$      -- lowered: what is still free of this receipt comes off the patient's credit, the rest is owed again (20270104307000)
      if unpaid > 0 and credit = 0 then
        select least(unpaid, z.free) into v from clinic_reception.receipt_lowers(pay.id) z; credit := -v; unpaid := unpaid - v;
      end if;
      lines := jsonb_build_array(
        jsonb_build_object('key', 'receipt', 'label', 'الإيصال', 'before', pay.amount, 'after', amt),$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
