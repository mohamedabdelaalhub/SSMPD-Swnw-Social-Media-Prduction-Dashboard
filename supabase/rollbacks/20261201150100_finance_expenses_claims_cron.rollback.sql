-- Rollback of 20261201150100_finance_expenses_claims_cron.sql — stops the hourly sync and removes its vault secret.
begin;
select cron.unschedule('swnw-expenses-claims-sync-hourly') where exists (select 1 from cron.job where jobname = 'swnw-expenses-claims-sync-hourly');
drop function if exists private.ec_sync_cron_fire();
drop function if exists public.ec_sync_token_valid(text);
delete from vault.secrets where name = 'swnw_ec_sync_cron_v1';
commit;
