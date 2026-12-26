-- Exact rollback of 20261224470000_pay_credit_choice. Refused once a payment, a drawer request or a withholding line names a device / maintenance invoice.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; t text; c text; begin
  if to_regclass('clinic_finance.credit_choice_saved_defs') is null then raise exception 'الملف 20261224470000 مش متطبق'; end if;
  foreach t in array array['supplier_payment_invoices', 'supplier_wht_lines', 'drawer_request_invoices'] loop
    execute format('select 1 from clinic_finance.%I where choice_id is not null limit 1', t) into c;
    if c is not null then raise exception 'فيه سداد أو طلب على فاتورة صيانة أو جهاز: الرجوع بقى مش ممكن'; end if;
  end loop;
  for r in select * from clinic_finance.credit_choice_saved_defs loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% اتغيرت بعد الملف ده: رجّع اللي بعده الأول', r.name; end if;
    execute r.def;
  end loop;
  foreach t in array array['supplier_payment_invoices', 'supplier_wht_lines', 'drawer_request_invoices'] loop
    select x.conname into strict c from pg_constraint x where x.conrelid = ('clinic_finance.' || t)::regclass and x.contype = 'c' and pg_get_constraintdef(x.oid) like '%num_nonnulls(receipt_id, opening_id, choice_id)%';
    execute format('alter table clinic_finance.%I drop column choice_id', t);
    execute format('alter table clinic_finance.%I drop constraint if exists %I', t, c);
    execute format('alter table clinic_finance.%I add constraint %I check (num_nonnulls(receipt_id, opening_id) = 1)', t, c);
  end loop;
end $$;
drop function clinic_finance.supplier_credit_open(uuid);
drop function clinic_finance.supplier_credit_rows();
drop function clinic_finance.supplier_credit_of(uuid);
drop function clinic_finance.supplier_credit_label(uuid);
drop table clinic_finance.credit_choice_saved_defs;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
