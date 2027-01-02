-- Exact rollback of 20270103303000_supplier_paid_outside.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.supplier_outside_payments') is null then raise exception 'الملف 20270103303000 غير مطبّق'; end if;
  if exists (select 1 from clinic_finance.supplier_actions where method = 'outside') then raise exception 'يوجد سداد مسجّل خارج الخزينة: لا يمكن التراجع قبل معالجته'; end if;
  for r in select * from clinic_finance.supplier_outside_saved_defs where new_md5 is not null loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% تغيّرت بعد هذا الملف: تراجع عن الأحدث أولًا', r.name; end if;
    execute r.def;
  end loop;
  alter table clinic_finance.supplier_actions drop constraint supplier_actions_method_check;
  execute 'alter table clinic_finance.supplier_actions add constraint supplier_actions_method_check ' || (select s.def from clinic_finance.supplier_outside_saved_defs s where s.name = 'method check');
end $$;
drop function public.clinic_finance_supplier_outside(text, jsonb);
drop function clinic_finance.supplier_outside_account(uuid);
drop function clinic_finance.supplier_outside_twins(uuid, text, uuid, numeric, date, uuid);
drop table clinic_finance.supplier_outside_payments;
drop table clinic_finance.supplier_outside_saved_defs;
drop table clinic_finance.supplier_outside_settings;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
