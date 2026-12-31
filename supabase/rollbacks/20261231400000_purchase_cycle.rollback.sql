-- Rollback of 20261231400000_purchase_cycle: the five functions get back the exact text they had, and the tables and functions of the cycle are dropped.
-- It refuses when an order was recorded: turn the cycle off instead (public.purchase_cycle('switch', {"branch_id": …, "on": false})), nothing of it is visible then.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$
declare r record; m text;
begin
  if to_regclass('clinic_finance.purchase_orders') is null then raise exception 'الملف غير مطبّق'; end if;
  if exists (select 1 from clinic_finance.purchase_orders) then raise exception 'سُجّلت طلبيات بالفعل: أوقف دورة الشراء بدل حذفها'; end if;
  for r in select * from (values
    ('public.inventory_receive_invoice(uuid,jsonb,text,date,text,uuid)', 'f2ce1adf3528af561b1c142809683b0e', '35375e770a3f27ae9c0fcc6b3d9db13e'),
    ('clinic_finance.inventory_document_before_header(uuid,jsonb,text,uuid)', '752df8949889637de23b727aff155d61', 'f18d5db80c28084dfa376c4a90c484ca'),
    ('clinic_finance.supplier_receive_base(uuid,jsonb,text)', '7a505d4c35607c679d7c054715bcfa49', 'ad58234c2b4d8d47368bc07f0ee53907'),
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', '01b608b20619e9e099c1ca241eb5a23a', '19bed8488b54d022c9cf472812ef62b9'),
    ('public.personal_home_inbox()', 'fec11c5a8247c901a4b8b715ea3fb9e1', '3851a53ce7f4b841225b17a06844fc0a')) t(sig, now_, was_) loop
    select md5(prosrc) into m from pg_proc where oid = to_regprocedure(r.sig);
    if m is distinct from r.now_ then raise exception 'نص الدالة % تغيّر بعد هذا الملف (%): ارجع بالأحدث أولًا', r.sig, m; end if;
    execute (select d.def from clinic_finance.purchase_saved_defs d where d.name = r.sig);
    select md5(prosrc) into m from pg_proc where oid = to_regprocedure(r.sig);
    if m is distinct from r.was_ then raise exception 'نص الدالة % بعد الرجوع غير مطابق (%)', r.sig, m; end if;
  end loop;
end $$;
drop trigger a_purchase_cycle on public.inventory_movements;
drop trigger a_purchase_cycle on clinic_finance.supplier_receipts;
drop trigger purchase_price_approved on clinic_finance.supply_price_reviews;
drop function public.purchase_cycle(text, jsonb);
drop function clinic_finance.purchase_order_json(uuid, boolean, boolean);
drop function clinic_finance.purchase_price_apply(jsonb, jsonb);
drop function clinic_finance.purchase_price_rows(uuid);
drop function clinic_finance.purchase_direct_guard();
drop function clinic_finance.purchase_price_guard();
drop function clinic_finance.purchase_stock_guard();
drop function clinic_finance.purchase_inbox_merge(jsonb);
drop function clinic_finance.purchase_notify(uuid, text[], text, uuid);
drop function clinic_finance.purchase_returning(jsonb);
drop function clinic_finance.purchase_receiving(uuid);
drop function clinic_finance.purchase_can(uuid, text);
drop function clinic_finance.purchase_store_branch(uuid);
drop table clinic_finance.purchase_saved_defs, clinic_finance.purchase_notices, clinic_finance.purchase_returns, clinic_finance.purchase_new_items, clinic_finance.purchase_lines,
  clinic_finance.purchase_orders, clinic_finance.purchase_rights, clinic_finance.purchase_settings;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
