-- Rollback of 20261201150000_money_scope_reception: drops the seven money-scope wrappers and puts the previous bodies back under
-- their public names (same arguments; grants re-applied as before), then drops the helpers. Read-only feature: no data to restore.
-- Deploy the previous reception JS with it.
begin;
-- the restored functions get back the grants their wrappers carried (copied before the wrappers are dropped)
create temp table rb_acl on commit drop as
select x.fn, a.grantee, a.privilege_type from unnest(array['public.clinic_reception_snapshot(uuid,date,date)', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)',
  'public.clinic_reception_invoice_print(uuid,uuid)', 'public.clinic_reception_legacy_packages(uuid,uuid)', 'public.clinic_reception_package_cancel_quote(uuid,uuid)',
  'public.clinic_reception_visit_supplies(uuid,text,jsonb)', 'public.clinic_reception_multi_payments(jsonb)']) x(fn)
  join pg_proc pp on pp.oid = x.fn::regprocedure, aclexplode(coalesce(pp.proacl, acldefault('f', pp.proowner))) a where a.grantee <> pp.proowner;
drop function public.clinic_reception_snapshot(uuid, date, date);
alter function clinic_reception.snapshot_before_money_scope(uuid, date, date) set schema public;
alter function public.snapshot_before_money_scope(uuid, date, date) rename to clinic_reception_snapshot;

drop function public.clinic_reception_doctor_payout(text, jsonb, uuid);
alter function clinic_finance.doctor_payout_before_money_scope(text, jsonb, uuid) set schema public;
alter function public.doctor_payout_before_money_scope(text, jsonb, uuid) rename to clinic_reception_doctor_payout;

drop function public.clinic_reception_invoice_print(uuid, uuid);
alter function clinic_reception.invoice_print_before_money_scope(uuid, uuid) set schema public;
alter function public.invoice_print_before_money_scope(uuid, uuid) rename to clinic_reception_invoice_print;

drop function public.clinic_reception_legacy_packages(uuid, uuid);
alter function clinic_reception.legacy_packages_before_money_scope(uuid, uuid) set schema public;
alter function public.legacy_packages_before_money_scope(uuid, uuid) rename to clinic_reception_legacy_packages;

drop function public.clinic_reception_package_cancel_quote(uuid, uuid);
alter function clinic_reception.package_cancel_quote_before_money_scope(uuid, uuid) set schema public;
alter function public.package_cancel_quote_before_money_scope(uuid, uuid) rename to clinic_reception_package_cancel_quote;

drop function public.clinic_reception_visit_supplies(uuid, text, jsonb);
alter function clinic_reception.visit_supplies_before_money_scope(uuid, text, jsonb) set schema public;
alter function public.visit_supplies_before_money_scope(uuid, text, jsonb) rename to clinic_reception_visit_supplies;

drop function public.clinic_reception_multi_payments(jsonb);
alter function clinic_reception.multi_payments_before_money_scope(jsonb) set schema public;
alter function public.multi_payments_before_money_scope(jsonb) rename to clinic_reception_multi_payments;

do $g$ declare r record; begin
  for r in select distinct fn from rb_acl loop execute format('revoke all on function %s from public, anon, authenticated', r.fn); end loop;
  for r in select * from rb_acl loop
    execute format('grant %s on function %s to %s', r.privilege_type, r.fn, case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
end $g$;
drop function clinic_reception.money_flag(jsonb, text, text, text);
drop function clinic_reception.drop_keys(jsonb, text[]);
drop function clinic_reception.money_strip(jsonb, text[], int);
drop function clinic_reception.money_key(text);
notify pgrst, 'reload schema';
commit;
