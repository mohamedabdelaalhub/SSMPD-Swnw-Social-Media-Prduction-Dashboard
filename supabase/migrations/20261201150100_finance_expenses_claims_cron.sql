-- «مصروفات ومطالبات» — hourly sync of the ads/claims sheet (help 424). SEPARATE from 20261201150000 on purpose:
-- ⚠ This file CREATES A NEW VAULT SECRET ('swnw_ec_sync_cron_v1', random, never leaves the server) that lets pg_cron call the ec-sync
--   edge function. Apply it ONLY after the owner approves that secret in main chat (main chat 7, 2026-12-01: «سر الـcron في vault:
--   هاخد موافقة المالك عليه وقت التطبيق»). Without this file the screen still works: «↻ تحديث الآن» runs the same sync by hand.
-- Before applying: check that EC_SYNC_URL below is the address the server's other pg_cron → edge calls use (self-hosted gateway).
-- Rollback: supabase/rollbacks/20261201150100_finance_expenses_claims_cron.rollback.sql (unschedules, drops the helpers and the secret)
begin;

do $$ begin
  if to_regprocedure('public.ec_ingest(jsonb)') is null then raise exception 'طبّق 20261201150000 الأول'; end if;
  if to_regprocedure('public.ec_sync_token_valid(text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from vault.decrypted_secrets where name = 'swnw_ec_sync_cron_v1') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(48), 'hex'), 'swnw_ec_sync_cron_v1',
      'مصروفات ومطالبات — pg_cron → ec-sync كل ساعة (موافقة المالك وقت التطبيق)');
  end if;
end $$;

create function public.ec_sync_token_valid(p_token text) returns boolean language plpgsql stable security definer set search_path = pg_catalog, vault as $$
declare stored text;
begin
  if auth.role() is distinct from 'service_role' then return false; end if;
  select decrypted_secret into stored from vault.decrypted_secrets where name = 'swnw_ec_sync_cron_v1' limit 1;
  return stored is not null and length(stored) > 32 and p_token = stored;
end $$;
revoke all on function public.ec_sync_token_valid(text) from public, anon, authenticated;
grant execute on function public.ec_sync_token_valid(text) to service_role;

create function private.ec_sync_cron_fire() returns bigint language plpgsql volatile security definer set search_path = pg_catalog, net, vault as $$
declare token text; id bigint;
begin
  select decrypted_secret into token from vault.decrypted_secrets where name = 'swnw_ec_sync_cron_v1' limit 1;
  if token is null then raise exception 'ec sync secret missing'; end if;
  select net.http_post(url := 'https://api.swnwclinics.com/functions/v1/ec-sync',   -- EC_SYNC_URL
    headers := jsonb_build_object('Content-Type', 'application/json', 'X-SW-EC-Token', token),
    body := '{}'::jsonb, timeout_milliseconds := 120000) into id;
  return id;
end $$;
revoke all on function private.ec_sync_cron_fire() from public, anon, authenticated;

select cron.schedule('swnw-expenses-claims-sync-hourly', '7 * * * *', 'select private.ec_sync_cron_fire();');

commit;
