-- Exact rollback of 20261217020000_supplier_pay_opening.sql. Refuses once a payment is allocated to an opening balance (rolling back
-- would lose what it settled). Restores clinic_finance_supplier_pay, supplier_statement_rows and clinic_finance_supplier_invoices.
begin;
do $$ begin
  if exists (select 1 from clinic_finance.supplier_payment_invoices where opening_id is not null) then
    raise exception 'فيه سداد اتربط برصيد افتتاحي — الرجوع هيضيع الربط، راجع قبل الرجوع'; end if;
end $$;
do $$ declare s record; begin for s in select * from clinic_finance.supplier_pay_opening_saved_defs loop execute s.def; end loop; end $$;
revoke all on function clinic_finance.supplier_statement_rows(uuid) from public, anon, authenticated;
drop function clinic_finance.supplier_opening_open(uuid);
drop function clinic_finance.supplier_opening_reserved(uuid);
drop function clinic_finance.supplier_opening_of(uuid);
drop index clinic_finance.supplier_payment_invoices_event_opening;
drop index clinic_finance.supplier_payment_invoices_action_opening;
alter table clinic_finance.supplier_payment_invoices drop constraint supplier_payment_invoices_one_target;
alter table clinic_finance.supplier_payment_invoices drop column opening_id;
alter table clinic_finance.supplier_payment_invoices alter column receipt_id set not null;
drop table clinic_finance.supplier_pay_opening_saved_defs;
notify pgrst, 'reload schema';
commit;
