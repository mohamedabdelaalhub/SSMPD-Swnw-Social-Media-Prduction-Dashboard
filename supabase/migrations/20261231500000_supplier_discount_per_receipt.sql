-- Month-end supplier discount: an order received in two deliveries is counted once.
-- Before: supplier_month_invoices() took the stock movements of the whole ORDER for every invoice of it, so two invoices of one order each showed the full
-- order and the discount was twice what it should be. Now an invoice counts only its own delivery (same created_at), like supplier_invoice_rows() and the supplier page.
-- Discounts already recorded are not touched.
-- Rollback: supabase/rollbacks/20261231500000_supplier_discount_per_receipt.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.supplier_month_invoices(uuid,date)', $q$m.reference_id = r.order_id and m.movement_type = 'receipt'$q$,
     $q$m.reference_id = r.order_id and m.movement_type = 'receipt' and m.created_at = r.created_at$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
