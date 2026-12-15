-- DIAGNOSTIC 3 (ROLLBACK) — «وضع التجربة» still times out for the owner (57014 at 14:17–14:25 and 15:11 / 15:13 UTC). Run as postgres.
-- A. who is holding things NOW: long-running / idle-in-transaction sessions and blocking chains (no query text beyond 120 chars).
-- B. as the OWNER's own account (active super_admin whose name contains «عبدالعال»; else the first super admin) under SET LOCAL ROLE
--    authenticated + his claims + the app's 8 s statement_timeout, each request the practice path fires, timed one by one:
--    open · snapshot(training) for today / the 7-day week / 31 days · line_relief 'pending' (training) · business_day · app_toasts_feed ·
--    snapshot(live, today) · and LAST a training reset (as the owner, like «ابدأ تدريب جديد»). Every call is in its own sub-block.
begin;
set local statement_timeout = '180s';
create temp table x(n serial, k text, v text) on commit drop;
grant insert, select on x to authenticated; grant usage on sequence x_n_seq to authenticated;

insert into x(k, v) select 'A session', a.pid || ' ' || coalesce(a.usename, '-') || ' ' || a.state || ' for ' || round(extract(epoch from now() - coalesce(a.xact_start, a.query_start))) || 's'
    || coalesce(' wait ' || a.wait_event_type || '/' || a.wait_event, '') || ' :: ' || left(regexp_replace(coalesce(a.query, ''), '\s+', ' ', 'g'), 120)
  from pg_stat_activity a
 where a.pid <> pg_backend_pid() and a.backend_type = 'client backend' and a.state <> 'idle'
   and now() - coalesce(a.xact_start, a.query_start) > interval '5 seconds' order by coalesce(a.xact_start, a.query_start) limit 20;
insert into x(k, v) select 'A blocked', bl.pid || ' blocked by ' || array_to_string(pg_blocking_pids(bl.pid), ',') || ' :: ' || left(regexp_replace(coalesce(bl.query, ''), '\s+', ' ', 'g'), 120)
  from pg_stat_activity bl where cardinality(pg_blocking_pids(bl.pid)) > 0;
insert into x(k, v) select 'A cron running', j.jobname || ' since ' || to_char(d.start_time at time zone 'Africa/Cairo', 'HH24:MI:SS')
  from cron.job_run_details d join cron.job j on j.jobid = d.jobid where d.status = 'running';

do $$
declare su uuid; me uuid; t uuid; live uuid; day date := (now() at time zone 'Africa/Cairo')::date; t0 timestamptz; r jsonb; e text; tmo text;
  procedure_names text[] := array['open', 'snap_today', 'snap_week', 'snap_month', 'line_relief', 'business_day', 'toasts', 'snap_live_today', 'reset'];
  step text;
begin
  select a.user_id, a.id into su, me from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' and a.name like '%عبدالعال%' order by a.created_at limit 1;
  if su is null then select a.user_id, a.id into su, me from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.created_at limit 1; end if;
  insert into x(k, v) values ('B account', 'super_admin ' || left(me::text, 8) || ', extra roles: ' || coalesce((select string_agg(role, ',') from public.admin_extra_roles where admin_id = me), '-'));
  select coalesce((select substring(c from 'statement_timeout=(.*)') from pg_roles, unnest(rolconfig) c where rolname = 'authenticated' and c like 'statement_timeout=%'), '8s') into tmo;
  t := clinic_reception.training_current(public.default_branch_id());
  select id into live from clinic_reception.workspaces where mode = 'live' and branch_id is not distinct from public.default_branch_id() order by created_at limit 1;
  insert into x(k, v) values ('B training ws', coalesce(left(t::text, 8), 'none') || ' services ' || (select count(*) from clinic_reception.services where workspace_id = t)
    || ' agreements ' || (select count(*) from clinic_reception.doctor_agreements where workspace_id = t) || ' members ' || (select count(*) from clinic_reception.members where workspace_id = t)
    || ' appointments ' || (select count(*) from clinic_reception.appointments where workspace_id = t));
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su::text, true);
  foreach step in array procedure_names loop
    perform set_config('statement_timeout', tmo, true);
    set local role authenticated;
    t0 := clock_timestamp(); e := null; r := null;
    begin
      case step
        when 'open' then r := public.clinic_reception_training('open'); t := coalesce((r->>'workspace_id')::uuid, t);
        when 'snap_today' then r := public.clinic_reception_snapshot(t, day, day);
        when 'snap_week' then r := public.clinic_reception_snapshot(t, day - 3, day + 3);
        when 'snap_month' then r := public.clinic_reception_snapshot(t, day - 15, day + 15);
        when 'line_relief' then r := public.clinic_reception_line_relief(t, 'pending', '{}'::jsonb, gen_random_uuid());
        when 'business_day' then r := public.clinic_reception_business_day('get', '{}'::jsonb);
        when 'toasts' then r := to_jsonb(public.app_toasts_feed());
        when 'snap_live_today' then r := public.clinic_reception_snapshot(live, day, day);
        when 'reset' then r := public.clinic_reception_training('reset');
      end case;
    exception when others then e := left(sqlstate || ' ' || sqlerrm, 140); end;
    reset role;
    perform set_config('statement_timeout', '180s', true);
    insert into x(k, v) values ('B ' || step, round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms ' || coalesce(e, 'ok ' || coalesce(length(r::text) / 1024, 0) || ' KB'));
  end loop;
end $$;
select n, k, v from x order by n;
rollback;
