-- Rollback of 20261202230000_own_patient_rate.sql: the previous command and service_operation come back, fee_rate and the payload
-- trigger are dropped. The two columns stay as data (own_patient_rate on contracts, patient_owner_provider_id on bookings) and are no
-- longer read; drop them by hand only on an owner order. Fees already computed are not recalculated.
begin;
set local lock_timeout = '5s';
drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_own_patient(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_own_patient(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
do $$ declare d text; begin
  select def into d from clinic_reception.auto_time_saved_defs where name = 'service_operation_before_own_patient';
  if d is null then raise exception 'النسخة المحفوظة من service_operation مش موجودة'; end if;
  execute d;
  delete from clinic_reception.auto_time_saved_defs where name = 'service_operation_before_own_patient';
end $$;
drop function if exists clinic_reception.fee_rate(uuid, uuid, numeric);
drop trigger if exists doctor_contracts_zz_own_patient_from_payload on clinic_finance.doctor_contracts;
drop function if exists clinic_finance.contract_own_patient_from_payload();
commit;
