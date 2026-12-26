-- Exact rollback of 20261224390000_drawer_supplier_invoice. Links already made between payments and invoices stay (they are ordinary rows of
-- clinic_finance.supplier_payment_invoices). The invoices named on requests not paid yet are dropped with the table: those requests go on as before the file.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.drawer_request_invoices') is null then raise exception 'الملف 20261224390000 مش متطبق'; end if;
  for r in select * from clinic_finance.drawer_invoice_saved_defs loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% اتغيرت بعد الملف ده: رجّع اللي بعده الأول', r.name; end if;
    execute r.def;
  end loop;
end $$;
drop function public.clinic_finance_drawer_request(text, jsonb);
alter function clinic_finance.drawer_request_before_invoices(text, jsonb) set schema public;
alter function public.drawer_request_before_invoices(text, jsonb) rename to clinic_finance_drawer_request;
revoke all on function public.clinic_finance_drawer_request(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_drawer_request(text, jsonb) to authenticated;
drop function clinic_finance.drawer_row_merge(jsonb);
alter function clinic_finance.drawer_row_merge_before_invoices(jsonb) rename to drawer_row_merge;
drop function clinic_finance.drawer_set_invoices(uuid, jsonb, uuid);
drop function clinic_finance.drawer_invoice_reserved(uuid);
drop table clinic_finance.drawer_request_invoices;
drop table clinic_finance.drawer_invoice_saved_defs;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
