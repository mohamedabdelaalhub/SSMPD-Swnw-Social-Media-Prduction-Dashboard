-- Rollback of 20261216600000_owner_secret_drop.sql: removes the function and the fingerprint log, and deletes the drop copy of the key from
-- Vault ('drop:ANTHROPIC_API_KEY'). Only the drop copy: the server's own places are not touched. If the key was not yet moved to the server,
-- the owner enters it again after the screen is back.
begin;
drop function if exists public.owner_secret_drop(text, text);
drop table if exists public.owner_secret_drops;
delete from vault.secrets where name = 'drop:ANTHROPIC_API_KEY';
notify pgrst, 'reload schema';
commit;
