-- Rollback of 20261208910000_vo_timeout_60min.sql: the Instinct sweep goes back to 30 minutes (body exactly as in
-- 20261122100000_vo_jobs.sql) and claude_design_requests.vo_wait (+ its guard trigger) is removed. Put the 30 minutes back in
-- ops/vo-worker/vo.py and scripts/reelkit/voices.py too, and finish (or fail) any request still waiting with a vo_wait first.
begin;

-- Lazy clean-up, run by every call below: 30-minute timeout, stale leases back to the queue, old audio dropped.
create or replace function ops_private.vo_sweep() returns void
language plpgsql security definer set search_path = pg_catalog, ops_private as $$
begin
  update ops_private.vo_jobs set status = 'timeout', error = coalesce(error, 'no voice within 30 minutes'), updated_at = now()
   where status in ('queued', 'leased', 'sent') and created_at < now() - interval '30 minutes';
  update ops_private.vo_jobs set status = case when attempts >= 3 then 'failed' else 'queued' end,
         error = case when attempts >= 3 then 'worker lease expired 3 times' else error end, worker = null, updated_at = now()
   where status = 'leased' and leased_at < now() - interval '5 minutes';
  update ops_private.vo_jobs set audio = null, updated_at = now()
   where audio is not null and created_at < now() - interval '7 days';
end $$;
revoke all on function ops_private.vo_sweep() from public, anon, authenticated;

drop trigger if exists trg_claude_design_requests_vo_wait_guard on public.claude_design_requests;
drop function if exists public.claude_design_requests_vo_wait_guard();
alter table public.claude_design_requests drop column if exists vo_wait;

commit;
