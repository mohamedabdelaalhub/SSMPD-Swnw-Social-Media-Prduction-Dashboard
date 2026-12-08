-- Rollback of 20261208110000_assistant_report_void.sql: the previous clinic_reception_assistant; pending report / void holds end.
begin;
update clinic_reception.assistant_actions set state = 'cancelled', decided_at = now() where kind in ('report', 'void') and state = 'pending';
drop function if exists public.clinic_reception_assistant(uuid, text, jsonb);
alter function clinic_reception.assistant_before_report_void(uuid, text, jsonb) set schema public;
alter function public.assistant_before_report_void(uuid, text, jsonb) rename to clinic_reception_assistant;
revoke all on function public.clinic_reception_assistant(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_assistant(uuid, text, jsonb) to authenticated;
drop function if exists clinic_reception.assistant_try_report(jsonb);
-- the report / void rows stay as history; the kind check keeps allowing them (nothing removed)
commit;
