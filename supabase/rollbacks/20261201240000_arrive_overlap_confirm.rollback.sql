-- Rollback of 20261201240000_arrive_overlap_confirm.sql: drops the wrapper and puts the previous function back (same signature,
-- same grants). Arrivals already recorded with an overlap stay as they are (normal appointments / visits; the audit rows stay).
begin;
set local lock_timeout = '5s';
drop function if exists public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_arrive_overlap(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_arrive_overlap(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
commit;
