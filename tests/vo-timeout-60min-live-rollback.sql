-- Live dry-run of 20261208910000_vo_timeout_60min.sql (Instinct voice: 60-minute timeout, owner 2026-12-08). ONE transaction ending
-- in ROLLBACK, run as postgres. Nothing is kept: the 3 test jobs and the test design request are rolled back; no e-mail is sent
-- (the worker only leases 'queued' jobs, and these are 'sent'/'done'). Output: PASS/FAIL notices + ONE table.
--   S1 sweep: a job asked 45 min ago stays 'sent' (NOT timed out)   S2 a job asked 61 min ago -> 'timeout', «no voice within 60 minutes»
--   S3 a done job is untouched   S4/S5 the same through vo_job_get   P1 vo_sweep still not executable by authenticated
--   G1 a plain page_manager's insert cannot set claude_design_requests.vo_wait   G2-G4 the queue sets it, finds it, clears it
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<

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

-- >>> END migration body <<<

create temp table vo60(n serial, step text, expected text, actual text, ok boolean);
grant all on vo60 to public; grant usage, select on sequence vo60_n_seq to public;

do $t$
declare j45 uuid; j61 uuid; jdone uuid; s45 text; s61 text; e61 text; sdone text; pm_uid uuid; pm_id uuid; cid uuid; rid uuid; w jsonb; err text;
begin
  -- the sweep: a job asked 45 min ago is still waiting, one asked 61 min ago times out, a done one is untouched
  insert into ops_private.vo_jobs (script, status, created_at, sent_at) values ('vo60 live test 45', 'sent', now() - interval '45 minutes', now() - interval '44 minutes') returning id into j45;
  insert into ops_private.vo_jobs (script, status, created_at, sent_at) values ('vo60 live test 61', 'sent', now() - interval '61 minutes', now() - interval '60 minutes') returning id into j61;
  insert into ops_private.vo_jobs (script, status, created_at, done_at) values ('vo60 live test done', 'done', now() - interval '90 minutes', now() - interval '80 minutes') returning id into jdone;
  perform ops_private.vo_sweep();
  select status into s45 from ops_private.vo_jobs where id = j45;
  select status, error into s61, e61 from ops_private.vo_jobs where id = j61;
  select status into sdone from ops_private.vo_jobs where id = jdone;
  insert into vo60(step, expected, actual, ok) values
    ('S1 sweep, job asked 45 min ago', 'sent (NOT timed out)', s45, s45 = 'sent'),
    ('S2 sweep, job asked 61 min ago', 'timeout · no voice within 60 minutes', s61 || ' · ' || coalesce(e61, ''), s61 = 'timeout' and e61 = 'no voice within 60 minutes'),
    ('S3 sweep, done job', 'done (untouched)', sdone, sdone = 'done');
  -- the gateway path (vo_job_get runs the sweep too) answers the same
  insert into vo60(step, expected, actual, ok) values
    ('S4 vo_job_get 45 min', 'sent', public.vo_job_get(j45)->>'status', public.vo_job_get(j45)->>'status' = 'sent'),
    ('S5 vo_job_get 61 min', 'timeout', public.vo_job_get(j61)->>'status', public.vo_job_get(j61)->>'status' = 'timeout');
  -- permissions unchanged: vo_sweep is not callable by a signed-in user
  insert into vo60(step, expected, actual, ok) values
    ('P1 authenticated execute vo_sweep', 'false', has_function_privilege('authenticated', 'ops_private.vo_sweep()', 'execute')::text,
     not has_function_privilege('authenticated', 'ops_private.vo_sweep()', 'execute'));

  -- claude_design_requests.vo_wait: the queue (server role) writes it, a staff insert can never set it
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'page_manager', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into pm_id, pm_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'page_manager' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if pm_id is null then raise exception 'no plain page_manager account to test with'; end if;
  select c.id into cid from public.content_items c
   where c.content_angle is distinct from 'character_reel'
     and not exists (select 1 from public.claude_design_requests x where x.content_id = c.id and x.status in ('pending', 'working'))
   order by c.created_at desc limit 1;
  if cid is null then raise exception 'no content item without an open design request'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pm_uid::text, true);
  begin
    set local role authenticated;
    insert into public.claude_design_requests (content_id, requested_by, status, vo_wait)
    values (cid, pm_id, 'pending', '{"vo": {"job_id": "planted"}}') returning id into rid;
    reset role;
  exception when others then
    reset role; get stacked diagnostics err = message_text;
  end;
  select vo_wait into w from public.claude_design_requests where id = rid;
  insert into vo60(step, expected, actual, ok) values
    ('G1 staff insert with vo_wait', 'row added, vo_wait null', coalesce(err, case when rid is null then 'no row' else coalesce(w::text, 'null') end),
     err is null and rid is not null and w is null);
  -- the queue (server role) marks it waiting, then clears it when the request is done
  if rid is not null then
    update public.claude_design_requests set status = 'working', vo_wait = jsonb_build_object('vo', jsonb_build_object('job_id', j45, 'asked_at', now() - interval '45 minutes')), updated_at = now() where id = rid;
    select vo_wait into w from public.claude_design_requests where id = rid;
    insert into vo60(step, expected, actual, ok) values ('G2 queue sets vo_wait', 'job id kept', w->'vo'->>'job_id', w->'vo'->>'job_id' = j45::text);
    -- resume query the next hourly run uses (docs/claude-content-style.md «Instinct VO wait»)
    insert into vo60(step, expected, actual, ok)
    select 'G3 resume query finds it', '1', count(*)::text, count(*) = 1 from public.claude_design_requests r
     where r.id = rid and r.status = 'working' and r.vo_wait is not null;
    update public.claude_design_requests set status = 'done', vo_wait = null, updated_at = now() where id = rid;
    select vo_wait into w from public.claude_design_requests where id = rid;
    insert into vo60(step, expected, actual, ok) values ('G4 cleared when done', 'null', coalesce(w::text, 'null'), w is null);
  end if;
end $t$;

do $n$
declare r record;
begin
  for r in select * from vo60 order by n loop
    raise notice '% % — expected: % · got: %', case when r.ok then 'PASS' else 'FAIL' end, r.step, r.expected, r.actual;
  end loop;
end $n$;
select n, step, expected, actual, case when ok then 'PASS' else 'FAIL' end as result from vo60 order by n;
rollback;
