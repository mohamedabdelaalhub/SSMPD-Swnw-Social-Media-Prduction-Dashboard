-- Exact rollback of 20261227140000_supplier_one_list.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; t text; begin
  if to_regclass('clinic_finance.supplier_ledger_saved_defs') is null then raise exception 'الملف 20261227140000 مش متطبق'; end if;
  foreach t in array array['supplier_payment_invoices', 'supplier_wht_lines', 'drawer_request_invoices'] loop
    execute format('select 1 from clinic_finance.%I z where z.choice_id is not null and not exists (select 1 from clinic_finance.asset_classifications c where c.id = z.choice_id) limit 1', t) into r;
    if r is not null then raise exception 'فيه سداد اتسجل على دين مش جهاز ولا صيانة: مش هينفع نرجع من غير ما يتراجع الأول'; end if;
  end loop;
  for r in select * from clinic_finance.supplier_ledger_saved_defs where new_md5 is not null loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% اتغيرت بعد الملف ده: رجّع اللي بعده الأول', r.name; end if;
  end loop;
  for r in select * from clinic_finance.supplier_ledger_saved_defs order by ord loop execute r.def; end loop;
  foreach t in array array['supplier_payment_invoices', 'supplier_wht_lines', 'drawer_request_invoices'] loop
    execute format('drop trigger supplier_choice_check on clinic_finance.%I', t);
    execute format('alter table clinic_finance.%I add constraint %I foreign key (choice_id) references clinic_finance.asset_classifications(id)', t, t || '_choice_id_fkey');
  end loop;
  -- the old formula comes back with exactly the rights it had
  if (select d.acl from clinic_finance.supplier_ledger_saved_defs d where d.name = 'clinic_finance.legacy_supplier_balance(uuid)') is not null then
  for r in select distinct x.grantee::regrole::text who from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x where p.oid = to_regprocedure('clinic_finance.legacy_supplier_balance(uuid)') and x.grantee not in (0, p.proowner) loop
    execute 'revoke all on function clinic_finance.legacy_supplier_balance(uuid) from ' || r.who; end loop;
  revoke all on function clinic_finance.legacy_supplier_balance(uuid) from public, anon, authenticated;
  for r in select case when x.grantee = 0 then 'public' else x.grantee::regrole::text end who from clinic_finance.supplier_ledger_saved_defs d, aclexplode(d.acl) x where d.name = 'clinic_finance.legacy_supplier_balance(uuid)' loop
    execute 'grant execute on function clinic_finance.legacy_supplier_balance(uuid) to ' || r.who; end loop;
  end if;
end $$;
drop function clinic_finance.supplier_choice_check();
drop function clinic_finance.supplier_debt_open(uuid, uuid);
drop function clinic_finance.supplier_debts(uuid);
drop function clinic_finance.supplier_ledger(uuid);
drop table clinic_finance.supplier_ledger_saved_defs;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
