-- Exact rollback of 20270103230000_store_accounts. Refused once an account of a store exists or the switch is on.
begin;
set local lock_timeout = '5s';

-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_finance.store_accounts') is null then raise exception 'الملف غير مطبّق'; end if;
  if (select enabled from clinic_finance.store_accounts_switch) or exists (select 1 from clinic_finance.store_accounts) then raise exception 'حسابات المخازن مستخدمة بالفعل: لا يمكن التراجع بهذا الملف'; end if;
end $$;
drop function public.store_accounts_preview();
drop trigger store_transfer_entry on public.inventory_movements;
drop trigger store_account_line on clinic_finance.lines;
drop function clinic_finance.store_transfer_entry();
drop function clinic_finance.store_account_line();
drop function clinic_finance.stock_lines_by_store(uuid[]);
drop function clinic_finance.stock_entry_stores(text, uuid);
drop function clinic_finance.is_stock_account(text);
drop table clinic_finance.store_accounts_switch;
drop table clinic_finance.store_accounts;
drop function clinic_finance.store_account_guard();
-- <<< rollback <<<

notify pgrst, 'reload schema';
commit;
