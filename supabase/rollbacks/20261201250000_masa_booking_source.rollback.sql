-- Rollback of 20261201250000_masa_booking_source.sql: puts the previous masa_import back and drops the read RPC.
-- The three columns stay (data only, nothing reads them after this); drop them by hand only on an owner order.
begin;
set local lock_timeout = '5s';
drop function if exists public.clinic_reception_masa_sources(uuid, text, jsonb);
drop function if exists public.clinic_reception_fallback_api(text, jsonb);
alter function clinic_reception.fallback_api_before_source(text, jsonb) set schema public;
alter function public.fallback_api_before_source(text, jsonb) rename to clinic_reception_fallback_api;
revoke all on function public.clinic_reception_fallback_api(text, jsonb) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then
  grant execute on function public.clinic_reception_fallback_api(text, jsonb) to service_role; end if; end $$;
drop function if exists clinic_reception.masa_source_group(int, text);
drop function if exists clinic_reception.masa_source_kind(int);
commit;
