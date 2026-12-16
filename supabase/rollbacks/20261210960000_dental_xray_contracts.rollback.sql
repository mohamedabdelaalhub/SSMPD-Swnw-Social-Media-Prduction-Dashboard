-- Rollback of 20261210960000_dental_xray_contracts.sql: removes exactly the 4 X-ray contracts, the scope / autofill rows this migration
-- created (the audit row stays; a 'dental_xray_contracts_rollback' row is added). Refused (nothing removed) when a contract was already used for a doctor fee (doctor_agreements / allocations):
-- then the contracts must be ENDED from «الحسابات ← الأطباء» instead (rule: paid history is never deleted).
begin;
set local lock_timeout = '5s';
do $$
declare ids uuid[];
begin
  if to_regclass('clinic_finance.dental_xray_contracts_applied') is null then raise exception 'الملف مش متطبّق'; end if;
  select array_agg(id) into ids from clinic_finance.dental_xray_contracts_applied where kind = 'contract';
  if exists (select 1 from clinic_reception.doctor_agreements a where a.finance_contract_id = any(ids))
     or exists (select 1 from clinic_finance.doctor_allocations a where a.contract_id = any(ids))
    then raise exception 'عقود الأشعة اتستخدمت في أتعاب فعلًا — مش هتتمسح؛ انهيها من «الحسابات ← الأطباء»'; end if;
  delete from clinic_reception.provider_scope_autofill a
   using clinic_finance.dental_xray_contracts_applied x
   where x.kind = 'scope' and a.provider_id = x.provider_id and a.service_code = x.service_code and a.contract_id = any(ids);
  delete from clinic_reception.provider_service_scopes sc
   using clinic_finance.dental_xray_contracts_applied x
   where x.kind = 'scope' and sc.provider_id = x.provider_id and sc.service_code = x.service_code;
  delete from clinic_finance.doctor_contracts where id = any(ids);
  -- the audit trail is kept; the rollback adds its own row
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  select o.admin_id, 'dental_xray_contracts_rollback', null, jsonb_build_object('contracts', to_jsonb(ids))
    from clinic_finance.owner_override o where o.scope = 'contracts' limit 1;
end $$;
drop table clinic_finance.dental_xray_contracts_applied;
commit;
