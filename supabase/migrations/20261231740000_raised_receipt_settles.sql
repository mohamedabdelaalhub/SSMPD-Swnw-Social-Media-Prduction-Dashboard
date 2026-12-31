-- A receipt whose amount is corrected UPWARDS by the accounts settles the visit first, as the cashier's own correction already does.
-- The rule in the guide: «الزيادة بتتحسب الأول من الباقي على الزيارة، واللي يفضل يبقى رصيد للمريض». public.clinic_reception_self_fix follows it; the approval of an accounts' request
--   (receipt_amount_fix) did not: the whole difference went to the patient's credit, the invoice stayed owed, and the doctor's fee stayed held as if the patient had not paid.
-- Now: the same steps in the approval. The difference goes on the invoices this very receipt pays, oldest first, up to what is still due
--   (receipt_amount_fix_due, account of the method → 1122); what is left is the patient's credit, as before.
-- Unchanged: who asks and who approves, the checks, a correction downwards, a receipt that pays no invoice (all credit), the cashier's own correction.
-- One branch of clinic_reception.review_operation_before_finance_only and one line of the preview (clinic_reception.correction_impact), patched on exact anchors. Past approvals are not touched.
-- Rollback: supabase/rollbacks/20261231740000_raised_receipt_settles.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^clinic_reception\.review_operation',
       $a$  else
    perform clinic_reception.post(p_workspace, 'receipt_amount_fix', r.id, 'تصحيح مبلغ إيصال — المريض دفع أكتر من المكتوب (رصيد للمريض)', account, '2150', -diff, dims);
    update clinic_reception.payments set credit_amount = credit_amount - diff where id = p.id;
  end if;$a$,
       $b$  else
    -- what the visit still owes first, on the invoices this receipt pays (as clinic_reception_self_fix); the rest is the patient's credit (20261231740000)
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
  end if;$b$),
      (2, '^clinic_reception\.correction_impact$',
       $a$credit := greatest(amt - pay.amount, 0); unpaid := greatest(pay.amount - amt, 0);$a$,
       $b$credit := greatest(amt - pay.amount, 0); unpaid := greatest(pay.amount - amt, 0);
      -- raised: what the visit still owes is settled first (a minus on «باقي على الزيارة»), the rest is credit (20261231740000)
      if credit > 0 then
        unpaid := -least(credit, coalesce((select sum(greatest(clinic_reception.due(nv.id), 0)) from clinic_reception.invoices nv where nv.workspace_id = p_workspace and nv.package_id is null
                    and nv.id in (select al.invoice_id from clinic_reception.allocations al where al.payment_id = pay.id and al.source = 'payment')), 0));
        credit := credit + unpaid;
      end if;$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
