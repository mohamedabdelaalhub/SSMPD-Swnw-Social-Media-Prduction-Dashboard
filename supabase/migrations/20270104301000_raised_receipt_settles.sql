-- A receipt whose amount is corrected UPWARDS settles the visit first; only what is left is the patient's credit. One answer to «what does this receipt still owe», for the accounts and the cashier.
-- The rule in the guide: «الزيادة بتتحسب الأول من الباقي على الزيارة، واللي يفضل يبقى رصيد للمريض».
-- Before: 1) the approval of an accounts' request (receipt_amount_fix) put the whole difference on the patient's credit: the invoice stayed owed and the doctor's fee stayed held.
--   2) the cashier's own correction (public.clinic_reception_self_fix) looked only for invoices the receipt pays DIRECTLY. Money taken before the service is posted pays its invoice through the
--   credit, so nothing was found and the same fault came back. With «التسجيل عند إنهاء الزيارة» on, every receipt taken before «إنهاء» is such a receipt.
-- Now both ask clinic_reception.receipt_owes: the invoices this receipt pays, directly or through its credit, then the other invoices of the visit it was taken for, oldest first.
-- The difference goes there up to what is due (receipt_amount_fix_due, account of the method → 1122), the rest is credit. Before «إنهاء» there is no invoice yet: the difference stays as money
--   paid in advance for that visit and the finish uses it, as it uses the receipt itself.
-- Unchanged: who asks and who approves, the checks, a correction downwards, a receipt of a package, a receipt taken for no visit. Past corrections are not touched.
-- Patched: clinic_reception.review_operation_before_finance_only, clinic_reception.correction_impact (the preview), public.clinic_reception_self_fix.
-- Rollback: supabase/rollbacks/20270104301000_raised_receipt_settles.rollback.sql — live test: tests/desk-fix-raised-receipt-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
-- the invoices a raised receipt settles first, in turn, each with something still due: those it pays (directly, or through its credit), then the others of the visit it was taken for
create function clinic_reception.receipt_owes(p_payment uuid) returns table(invoice_id uuid, turn bigint)
language sql stable security definer set search_path = pg_catalog, public as $$
  with mine as (select a.invoice_id from clinic_reception.allocations a where a.payment_id = p_payment and a.source = 'payment'
                union select a.invoice_id from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id where u.payment_id = p_payment)
  select i.id, row_number() over (order by i.id not in (select m.invoice_id from mine m), i.created_at, i.id)
    from clinic_reception.payments p join clinic_reception.invoices i on i.workspace_id = p.workspace_id
   where p.id = p_payment and i.package_id is null
     and (i.id in (select m.invoice_id from mine m) or i.visit_id = (select t.visit_id from clinic_reception.payment_visits t where t.payment_id = p.id and t.visit_id is not null))
     and clinic_reception.due(i.id) > 0 $$;
revoke all on function clinic_reception.receipt_owes(uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_reception.receipt_owes(uuid) from service_role; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', array['fce5d1cdf81e11f192253004728ccfc6'], array['994b8d52792752e021154cf4e42e90c1']),
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', array['3a657b5f253656d967d4bb1368b34925'], array['d1eeb8864b176dfe6285f4d70179f40e']),
    ('public.clinic_reception_self_fix(uuid,text,jsonb,uuid)', array['947da5ed8d698a60b04d10a2027cc631'], array['842727cca8cf36d63388c4e0d1cf3547'])) t(f, was, now_) loop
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
  end if;$q$),
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', $q$credit := greatest(amt - pay.amount, 0); unpaid := greatest(pay.amount - amt, 0);$q$,
     $q$credit := greatest(amt - pay.amount, 0); unpaid := greatest(pay.amount - amt, 0);
      -- raised: what the visit still owes is settled first (a minus on «باقي على الزيارة»), the rest is credit (20270104301000)
      if credit > 0 then
        unpaid := -least(credit, coalesce((select sum(clinic_reception.due(q.invoice_id)) from clinic_reception.receipt_owes(pay.id) q), 0));
        credit := credit + unpaid;
      end if;$q$),
    ('public.clinic_reception_self_fix(uuid,text,jsonb,uuid)', $q$from clinic_reception.invoices i
                where i.workspace_id = p_workspace and i.package_id is null
                  and i.id in (select a.invoice_id from clinic_reception.allocations a where a.payment_id = pay.id and a.source = 'payment') order by i.created_at, i.id for update of i loop$q$,
     $q$from clinic_reception.receipt_owes(pay.id) w_ join clinic_reception.invoices i on i.id = w_.invoice_id order by w_.turn for update of i loop$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
