-- Exact rollback of 20261216430000_supplier_return_by_invoice.sql. Refuses once a return batch exists (rolling back would lose which
-- lines form one return / debit note). Restores supplier_action_rows and clinic_finance_supplier_invoices from the saved definitions.
begin;
do $$ begin
  if exists (select 1 from clinic_finance.supplier_return_batches) then raise exception 'فيه مرتجعات اتسجلت بالفاتورة — الرجوع هيضيع تجميعها، راجع قبل الرجوع'; end if;
end $$;
drop function public.clinic_finance_supplier_return(text, jsonb);
drop function clinic_finance.supplier_return_doc(uuid);
do $$ declare s record; begin for s in select * from clinic_finance.supplier_return_saved_defs loop execute s.def; end loop; end $$;
drop table clinic_finance.supplier_return_batches;
drop table clinic_finance.supplier_return_saved_defs;
notify pgrst, 'reload schema';
commit;
