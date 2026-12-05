-- Rollback for 20261205310000_contract_name_from_hr.sql: new contracts keep the typed name again. Names already written stay as they are
-- (the one-time script's own before list is the record to restore from, if ever needed).
begin;
drop trigger if exists doctor_contracts_name_from_hr on clinic_finance.doctor_contracts;
drop function if exists clinic_finance.contract_name_from_hr();
drop function if exists clinic_finance.hr_contract_name(text);
commit;
