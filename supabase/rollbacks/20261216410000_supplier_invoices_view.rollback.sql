-- Exact rollback of 20261216410000_supplier_invoices_view.sql: the migration only ADDED four read-only functions; dropping them
-- returns the database to its prior state (no table, row, trigger or existing function was changed).
begin;
drop function if exists public.clinic_finance_supplier_invoices(text, jsonb);
drop function if exists clinic_finance.supplier_statement_rows(uuid);
drop function if exists clinic_finance.supplier_action_rows();
drop function if exists clinic_finance.supplier_invoice_rows();
commit;
