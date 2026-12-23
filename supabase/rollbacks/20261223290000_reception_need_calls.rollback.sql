-- Rollback of 20261223290000_reception_need_calls. Only new functions: nothing else to restore.
begin;
set local lock_timeout = '3s';
drop function public.clinic_reception_need(uuid, text, jsonb);
drop function clinic_reception.need_out(text, jsonb);
drop function clinic_reception.doctor_service_ids(uuid, date, uuid[]);
drop function clinic_reception.gate_known();
commit;
