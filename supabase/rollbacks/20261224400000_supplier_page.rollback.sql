-- Rollback of 20261224400000_supplier_page: the function, its helpers, the two storage rules and the two tables go. It stops while a supplier's new data or a file is saved, so nothing
-- is lost by mistake: set swnw.supplier_page_drop = 'yes' first to drop them too. Uploaded files stay in the private bucket.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('clinic_finance.supplier_profiles') is null then raise exception 'الملف مش مطبق'; end if;
  if to_regprocedure('public.clinic_finance_owe(text,jsonb)') is not null then raise exception 'ارجع عن «اللي علينا واللي لينا» (20261224410000) الأول'; end if;
  if (exists (select 1 from clinic_finance.supplier_profiles) or exists (select 1 from clinic_finance.supplier_files)) and coalesce(current_setting('swnw.supplier_page_drop', true), '') <> 'yes' then
    raise exception 'فيه بيانات أو مستندات موردين متسجلة هتضيع. خد نسخة منها الأول.'; end if;
end $$;
drop policy supplier_files_insert on storage.objects;
drop policy supplier_files_select on storage.objects;
drop function public.supplier_file_allowed(text, boolean);
drop function public.clinic_finance_supplier_page(text, jsonb);
drop function clinic_finance.supplier_page(uuid);
drop function clinic_finance.supplier_list_rows();
drop function clinic_finance.supplier_free_rows();
drop function clinic_finance.supplier_line_rows();
drop function clinic_finance.supplier_offset_rows();
drop function clinic_finance.supplier_page_writer();
drop table clinic_finance.supplier_files;
drop table clinic_finance.supplier_profiles;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
