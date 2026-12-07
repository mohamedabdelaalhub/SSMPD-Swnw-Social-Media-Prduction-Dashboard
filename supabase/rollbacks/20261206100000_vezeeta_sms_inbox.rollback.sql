-- Rollback of 20261206100000_vezeeta_sms_inbox.sql: the three functions and the table go (the stored SMS go with the table).
-- Turn the phone forwarder off first, or its posts will fail until the migration is re-applied.
begin;
drop function if exists public.vezeeta_sms_mark(uuid, uuid, text, text);
drop function if exists public.vezeeta_sms_list(uuid, text, integer);
drop function if exists public.vezeeta_sms_ingest(text, text, text, timestamptz);
drop table if exists public.vezeeta_sms;
commit;
