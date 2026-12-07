-- Rollback of supabase/migrations/20261207700000_social_agent_messages.sql.
-- Removes the seed only while it is still the untouched default (both pages false); a value someone already changed is kept.
begin;
delete from public.social_settings
 where key = 'agent_messages' and value = '{"sono":false,"dr_dina":false}'::jsonb;
commit;
