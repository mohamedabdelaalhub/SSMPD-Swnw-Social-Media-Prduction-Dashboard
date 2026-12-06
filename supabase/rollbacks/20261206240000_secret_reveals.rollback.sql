-- Rollback of 20261206240000_secret_reveals.sql: the log function and the audit table go. The bell notices already sent stay.
-- Remove the edge function vezeeta-sms-key first (scripts/deploy/vezeeta-sms-key-edge.sh --rollback), or it answers ingest_failed.
begin;
drop function if exists public.secret_reveal_log(uuid, text, text, text);
drop table if exists public.secret_reveals;
commit;
