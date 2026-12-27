-- Exact rollback of 20261219360000_pharmacy_discount_invoice: refused once a pharmacy invoice line exists (its figures would be lost).
-- Moves clinic_finance.inventory_direct_invoice_before_pharmacy back to public.inventory_direct_invoice, drops the wrapper, the
-- ceiling trigger / function / column and the (empty) pharmacy_invoice_lines table. Nothing else is touched.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
begin
  if to_regprocedure('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)') is null then raise exception 'الملف 20261219360000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.pharmacy_invoice_lines) then raise exception 'فيه فواتير صيدلية متسجّلة — مينفعش الرجوع'; end if;
  drop function public.inventory_direct_invoice(text, jsonb);
  alter function clinic_finance.inventory_direct_invoice_before_pharmacy(text, jsonb) rename to inventory_direct_invoice;
  alter function clinic_finance.inventory_direct_invoice(text, jsonb) set schema public;
  revoke all on function public.inventory_direct_invoice(text, jsonb) from public, anon;
  grant execute on function public.inventory_direct_invoice(text, jsonb) to authenticated;
  drop table clinic_finance.pharmacy_invoice_lines;
  drop trigger zzz_inventory_max_sale_price on public.inventory_items;
  drop function public.inventory_max_sale_price_guard();
  alter table public.inventory_items drop column max_sale_price;
end $$;
-- <<< rollback <<<
commit;
