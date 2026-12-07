-- Rollback of 20261207730000_agent_messages_flags.sql: drops the read-only flags function. social_settings is untouched.
begin;
drop function if exists public.clinic_reception_agent_messages_flags();
commit;
