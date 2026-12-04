-- Rollback of 20261205250000_nurse_contracts_auto: drops the triggers, functions and the template table. Pending requests already
-- filed by it stay (ordinary requests: the reviewer approves or rejects them in «الحسابات ← الأطباء»).
begin;
drop trigger zz_nurse_contracts_auto on clinic_people.people;
drop trigger zz_nurse_contracts_auto_upd on clinic_people.people;
drop trigger zz_nurse_contracts_auto on public.admins;
drop trigger zz_nurse_contracts_auto on public.admin_extra_roles;
drop function public.clinic_finance_nurse_template(text, jsonb);
drop function clinic_finance.nurse_contracts_people_trg(), clinic_finance.nurse_contracts_admin_trg();
drop function clinic_finance.ensure_nurse_contracts(uuid, uuid), clinic_finance.is_nurse_person(uuid);
drop table clinic_finance.nurse_contract_template;
commit;
