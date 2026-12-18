-- Instant Messenger replies (owner 2026-12-18 «زي واتساب»): two paths can now see the same inbound message — the Meta webhook (seconds) and the cron poll (safety net).
-- This is the claim that makes sure they never answer the SAME message twice:
--   public.social_claim_message(p_id, p_ttl_seconds) → true for the FIRST caller, false for everyone else until the claim is older than the TTL
--   (default 120 s: a path that died halfway does not block the message forever; a message that was already answered is stopped by its status anyway).
--   p_id = the social_messages id ('facebook:<mid>'). One row per message, atomic (insert … on conflict do update … where expired).
-- Service role only (edge functions). No data of customers: ids + timestamps. Old claims are pruned by the function itself (older than 3 days).
-- Nothing removed. Rollback: supabase/rollbacks/20261218280000_social_message_claims.rollback.sql
-- Live dry-run (rolled back): tests/social-message-claims-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.social_messages') is null then raise exception 'social_messages مش موجود'; end if;
  if to_regclass('public.social_message_claims') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table public.social_message_claims (
  message_id text primary key,
  claimed_at timestamptz not null default now()
);
alter table public.social_message_claims enable row level security;   -- no policies: only the SECURITY DEFINER function below touches it
revoke all on public.social_message_claims from public, anon, authenticated;

create function public.social_claim_message(p_id text, p_ttl_seconds integer default 120) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
declare got text;
begin
  if p_id is null or length(p_id) = 0 or length(p_id) > 200 then return false; end if;
  -- housekeeping: claims of messages older than 3 days are of no use (the message is long answered or expired)
  delete from public.social_message_claims where claimed_at < now() - interval '3 days';
  insert into public.social_message_claims(message_id, claimed_at) values (p_id, now())
  on conflict (message_id) do update set claimed_at = excluded.claimed_at
    where public.social_message_claims.claimed_at < now() - make_interval(secs => greatest(coalesce(p_ttl_seconds, 120), 1))
  returning message_id into got;
  return got is not null;
end $$;
revoke all on function public.social_claim_message(text, integer) from public, anon, authenticated;
grant execute on function public.social_claim_message(text, integer) to service_role;
comment on function public.social_claim_message(text, integer) is 'claim رسالة وارد (2026-12-18): أول واحد يرجع true — الـwebhook أو الـpoll، عشان مفيش رد مرتين';

commit;
