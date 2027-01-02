-- Month-end supplier discount: an order received in two deliveries is counted once.
-- Before: supplier_month_invoices() took the stock movements of the whole ORDER for every invoice of it, so two invoices of one order each showed the full
-- order and the discount was twice what it should be. Now an invoice counts only its own delivery (same created_at), like supplier_invoice_rows() and the supplier page.
-- Discounts already recorded are not touched.
-- Rollback: supabase/rollbacks/20270104210000_supplier_discount_per_receipt.rollback.sql — live test: tests/check-fix-supplier-discount-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.supplier_month_invoices(uuid,date)', array['7643062b58a1da8209a21532f7aaa452'], array['1f417a27286593498c9c53eea179be90'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.supplier_month_invoices(uuid,date)', $q$m.reference_id = r.order_id and m.movement_type = 'receipt'$q$,
     $q$m.reference_id = r.order_id and m.movement_type = 'receipt' and m.created_at = r.created_at$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
