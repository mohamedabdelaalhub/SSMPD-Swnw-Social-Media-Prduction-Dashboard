-- Rollback of 20261231500000_supplier_discount_per_receipt: the changed lines go back letter for letter. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.supplier_month_invoices(uuid,date)', $q$m.reference_id = r.order_id and m.movement_type = 'receipt' and m.created_at = r.created_at$q$,
     $q$m.reference_id = r.order_id and m.movement_type = 'receipt'$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
