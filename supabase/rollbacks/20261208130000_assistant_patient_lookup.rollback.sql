-- Rollback of 20261208130000_assistant_patient_lookup.sql: the previous clinic_reception_assistant; the lookup function and the name key go.
-- Files already attached to the workspace stay (the booking screen's own attach — nothing to undo).
begin;
drop function if exists public.clinic_reception_assistant(uuid, text, jsonb);
alter function clinic_reception.assistant_before_patient_lookup(uuid, text, jsonb) set schema public;
alter function public.assistant_before_patient_lookup(uuid, text, jsonb) rename to clinic_reception_assistant;
revoke all on function public.clinic_reception_assistant(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_assistant(uuid, text, jsonb) to authenticated;
drop function if exists public.clinic_reception_patient_lookup(uuid, text);
drop function if exists clinic_reception.name_key(text);
commit;
