-- Rollback of 20261220050000_supplier_pay_amount_wht.sql — exact: the previous clinic_finance_supplier_pay gets its public name and
-- grants back, the approval posting gets its saved text back, the helpers / tables / supplier column go.
-- Refuses once a withholding exists (its entries and notice would lose their details).
begin;
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from clinic_finance.supplier_wht) then raise exception 'فيه خصم من المنبع متسجل — الرجوع هيضيّع تفاصيله وإشعاراته'; end if;
end $$;
-- >>> rollback >>>
drop function public.clinic_finance_supplier_pay(text, jsonb);
alter function clinic_finance.supplier_pay_before_wht(text, jsonb) set schema public;
alter function public.supplier_pay_before_wht(text, jsonb) rename to clinic_finance_supplier_pay;
revoke all on function public.clinic_finance_supplier_pay(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_supplier_pay(text, jsonb) to authenticated;
do $unpatch$
declare d text;
begin
  select def into d from clinic_finance.supplier_wht_saved_defs where sig <> 'public.clinic_finance_supplier_pay(text,jsonb)';
  if d is null then raise exception 'النسخة المحفوظة من قيد الاعتماد مش موجودة'; end if;
  execute d;
end $unpatch$;
drop function clinic_finance.supplier_wht_post(uuid);
drop function clinic_finance.supplier_wht_amount(uuid);
drop function clinic_finance.supplier_allocate(uuid, numeric);
drop function clinic_finance.supplier_open_lines(uuid);
drop function clinic_finance.split_cents(numeric, numeric[]);
drop table clinic_finance.supplier_wht_lines;
drop table clinic_finance.supplier_wht;
drop table clinic_finance.supplier_wht_saved_defs;
alter table public.inventory_suppliers drop column tax_registration_no;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
