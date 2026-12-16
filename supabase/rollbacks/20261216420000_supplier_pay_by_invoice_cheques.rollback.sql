-- Exact rollback of 20261216420000_supplier_pay_by_invoice_cheques.sql. It refuses while anything made by it is in use (a cheque, a
-- payment linked to invoices, a posting on 2113): rolling back would lose that record. Restores supplier_command and step A's
-- three read functions from the saved definitions, the method check, and removes account 2113.
begin;
do $$
begin
  if exists (select 1 from clinic_finance.supplier_cheques) or exists (select 1 from clinic_finance.supplier_actions where method = 'cheque') then
    raise exception 'فيه شيكات اتسجلت — الرجوع هيضيعها، راجع قبل الرجوع'; end if;
  if exists (select 1 from clinic_finance.supplier_payment_invoices) then raise exception 'فيه سداد اتربط بفواتير — الرجوع هيضيع الربط، راجع قبل الرجوع'; end if;
  if exists (select 1 from clinic_finance.lines where account = '2113') then raise exception 'فيه قيود على 2113 — راجع قبل الرجوع'; end if;
end $$;
drop function public.clinic_finance_supplier_pay(text, jsonb);
drop function clinic_finance.supplier_invoice_open(uuid);
drop trigger trg_supplier_cheque_void on clinic_finance.supplier_actions;
drop function clinic_finance.supplier_cheque_void();
drop function clinic_finance.supplier_invoice_rows();
drop function clinic_finance.supplier_statement_rows(uuid);
do $$ declare s record; begin for s in select * from clinic_finance.supplier_pay_saved_defs loop execute s.def; end loop; end $$;
revoke all on function clinic_finance.supplier_invoice_rows() from public, anon, authenticated;
revoke all on function clinic_finance.supplier_statement_rows(uuid) from public, anon, authenticated;
drop table clinic_finance.supplier_cheques;
drop table clinic_finance.supplier_payment_invoices;
alter table clinic_finance.supplier_actions drop constraint supplier_actions_method_check;
alter table clinic_finance.supplier_actions add constraint supplier_actions_method_check check (method in ('cash', 'bank', 'instapay'));
delete from clinic_finance.accounts where code = '2113';
drop table clinic_finance.supplier_pay_saved_defs;
notify pgrst, 'reload schema';
commit;
