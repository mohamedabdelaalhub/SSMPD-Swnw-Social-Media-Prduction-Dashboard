-- Rollback of 20261130300000_doctor_contracts_all.sql (the screen falls back to the snapshot list).
begin;
drop function if exists public.clinic_finance_doctor_contracts_all();
commit;
