-- Rollback of 20261218280000_social_message_claims.sql: drops the claim function and table (claims are throwaway; no customer data).
-- Before rolling back, turn the instant path off (META_INSTANT_REPLIES unset) or redeploy the previous edge functions: without the claim the instant path refuses to reply (fail closed).
begin;
drop function if exists public.social_claim_message(text, integer);
drop table if exists public.social_message_claims;
commit;
