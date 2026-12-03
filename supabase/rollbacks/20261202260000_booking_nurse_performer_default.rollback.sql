-- Rollback of 20261202260000_booking_nurse_performer_default.sql: the previous command comes back (nursing «تنفيذ» without a
-- performer is refused again unless the caller is a nurse). Orders already executed keep their performed_by; audit rows stay.
begin;
set local lock_timeout = '5s';
drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_booking_nurse(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_booking_nurse(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
drop function clinic_reception.booking_nurse(uuid);
commit;
