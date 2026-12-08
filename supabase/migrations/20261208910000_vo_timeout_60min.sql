-- Instinct voice-over: 60-minute timeout instead of 30 (owner 2026-12-08: «انستنكت بياخد من 25 دقيقة ل 30 دقيقة او اكتر ...
-- نخليها 45 دقيقة او ساعة»). Same 60 minutes everywhere: this sweep, the server worker (ops/vo-worker/vo.py DB_TIMEOUT) and
-- reelkit (scripts/reelkit/voices.py VO["timeout"]), so no place cuts off before another.
-- * ops_private.vo_sweep(): identical to 20261122100000_vo_jobs.sql except '30 minutes' -> '60 minutes' (interval + error text).
-- * public.claude_design_requests.vo_wait (new, nullable jsonb): the design queue runs every hour, so a run does not sit through the
--   60 minutes. When the voice is still coming it saves here what the next run needs to resume the SAME Instinct job
--   ({vo: OUT/vo_wait.json from reelkit, story: the storyboard, media: the clips it used}) and leaves the request 'working';
--   the next run resumes it (docs/claude-content-style.md «Instinct VO wait»). Written by the queue (server role) only: staff
--   inserts can never set it (trigger below). Cleared when the request is finished.
-- Rollback: supabase/rollbacks/20261208910000_vo_timeout_60min.rollback.sql (back to 30 minutes, column dropped).
begin;

-- Lazy clean-up, run by every call below: 60-minute timeout, stale leases back to the queue, old audio dropped.
create or replace function ops_private.vo_sweep() returns void
language plpgsql security definer set search_path = pg_catalog, ops_private as $$
begin
  update ops_private.vo_jobs set status = 'timeout', error = coalesce(error, 'no voice within 60 minutes'), updated_at = now()
   where status in ('queued', 'leased', 'sent') and created_at < now() - interval '60 minutes';
  update ops_private.vo_jobs set status = case when attempts >= 3 then 'failed' else 'queued' end,
         error = case when attempts >= 3 then 'worker lease expired 3 times' else error end, worker = null, updated_at = now()
   where status = 'leased' and leased_at < now() - interval '5 minutes';
  update ops_private.vo_jobs set audio = null, updated_at = now()
   where audio is not null and created_at < now() - interval '7 days';
end $$;
revoke all on function ops_private.vo_sweep() from public, anon, authenticated;

alter table public.claude_design_requests add column if not exists vo_wait jsonb;
comment on column public.claude_design_requests.vo_wait is
  'Instinct voice still coming (< 60 min): what the next design-queue run needs to resume the same job. Queue (server role) only; null when not waiting.';

create or replace function public.claude_design_requests_vo_wait_guard() returns trigger
language plpgsql set search_path = pg_catalog, public as $$
begin
  if current_user in ('authenticated', 'anon') then
    new.vo_wait := case when tg_op = 'UPDATE' then old.vo_wait else null end;
  end if;
  return new;
end $$;
revoke all on function public.claude_design_requests_vo_wait_guard() from public, anon, authenticated;
drop trigger if exists trg_claude_design_requests_vo_wait_guard on public.claude_design_requests;
create trigger trg_claude_design_requests_vo_wait_guard before insert or update on public.claude_design_requests
  for each row execute function public.claude_design_requests_vo_wait_guard();

commit;
