-- Rollback of 20261208100000_assistant_cancel_reschedule.sql: the previous clinic_reception_assistant; pending cancel / reschedule holds end.
begin;
update clinic_reception.assistant_actions set state = 'cancelled', decided_at = now() where kind in ('cancel', 'reschedule') and state = 'pending';
drop function if exists public.clinic_reception_assistant(uuid, text, jsonb);
alter function clinic_reception.assistant_before_cancel_reschedule(uuid, text, jsonb) set schema public;
alter function public.assistant_before_cancel_reschedule(uuid, text, jsonb) rename to clinic_reception_assistant;
revoke all on function public.clinic_reception_assistant(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_assistant(uuid, text, jsonb) to authenticated;
drop function if exists clinic_reception.assistant_try(uuid, text, jsonb);
-- the cancel / reschedule rows stay as history; the kind check keeps allowing them, the booking index stays per booking (nothing removed)
drop index if exists clinic_reception.assistant_actions_appt_change_idx;
commit;
