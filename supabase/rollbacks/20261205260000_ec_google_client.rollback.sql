-- Rollback of 20261205260000_ec_google_client: drops the functions and the two vault secrets (the edge functions then fall back to the
-- env vars GOOGLE_OAUTH_CLIENT_ID / _SECRET). Audit rows stay.
begin;
drop function public.ec_google_client(text, jsonb);
drop function public.ec_google_client_get();
delete from vault.secrets where name in ('swnw_ec_google_client_id', 'swnw_ec_google_client_secret');
commit;
