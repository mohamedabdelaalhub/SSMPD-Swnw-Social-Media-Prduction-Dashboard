-- Rollback of 20261207720000_package_session_count.sql («عدد الجلسات» في حجز الباقة). The previous command comes back; bookings made with
-- 2–3 sessions stay as they are (their first visit number keeps the package link; the extra visit numbers are dropped with the column).
begin;
drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_package_sessions(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_package_sessions(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
drop function if exists clinic_reception.package_session_visits(uuid, uuid, integer, uuid, integer, uuid);
drop function if exists clinic_reception.package_taken_visits(uuid, uuid);
alter table clinic_reception.appointments drop column if exists package_visits;
commit;
