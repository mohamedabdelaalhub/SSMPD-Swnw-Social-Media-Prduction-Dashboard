-- DIAGNOSTIC (ends in ROLLBACK, writes nothing kept) — «وضع التجربة» snapshot timeout on live (owner phone 2026-12-15).
-- Times clinic_reception_snapshot for TODAY on (a) the current training workspace and (b) the live workspace, as an active super admin,
-- and lists the functions that ate the time in each call (pg_stat_xact_user_functions deltas: calls / total / self ms).
-- Needs a superuser session (SET track_functions). statement_timeout is raised to 120s for this transaction only.
begin;
set local statement_timeout = '120s';
set local track_functions = 'all';
create temp table d_fn(run text, fn text, calls bigint, total_ms numeric, self_ms numeric) on commit drop;
create temp table d_run(run text, ws uuid, ms numeric, err text, size_kb int) on commit drop;
create temp table d_base on commit drop as select funcid, calls, total_time, self_time from pg_stat_xact_user_functions limit 0;

do $$
declare su uuid; t uuid; live uuid; day date := (now() at time zone 'Africa/Cairo')::date; t0 timestamptz; r jsonb; e text; run text; w uuid;
begin
  select xr_a.user_id into su from public.admins xr_a where xr_a.active and xr_a.user_id is not null and xr_a.role = 'super_admin' order by xr_a.created_at limit 1;
  t := clinic_reception.training_current(public.default_branch_id());
  select id into live from clinic_reception.workspaces where mode = 'live' and branch_id is not distinct from public.default_branch_id() order by created_at limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su::text, true);
  foreach run in array array['training', 'live'] loop
    w := case run when 'training' then t else live end;
    delete from d_base; insert into d_base select funcid, calls, total_time, self_time from pg_stat_xact_user_functions;
    t0 := clock_timestamp(); e := null; r := null;
    begin r := public.clinic_reception_snapshot(w, day, day); exception when others then e := left(sqlstate || ' ' || sqlerrm, 200); end;
    insert into d_run values (run, w, round(extract(epoch from clock_timestamp() - t0) * 1000), e, coalesce(length(r::text) / 1024, 0));
    insert into d_fn select run, s.schemaname || '.' || s.funcname, s.calls - coalesce(b.calls, 0),
           round((s.total_time - coalesce(b.total_time, 0))::numeric, 1), round((s.self_time - coalesce(b.self_time, 0))::numeric, 1)
      from pg_stat_xact_user_functions s left join d_base b on b.funcid = s.funcid
     where s.calls - coalesce(b.calls, 0) > 0;
  end loop;
end $$;

select 'run' k, run, ws::text, ms, err, size_kb from d_run
union all select 'counts', 'training', null, (select count(*) from clinic_reception.services where workspace_id = (select ws from d_run where run = 'training')), 'services', null
union all select 'counts', 'training', null, (select count(*) from clinic_reception.providers where workspace_id = (select ws from d_run where run = 'training')), 'providers', null
union all select 'counts', 'training', null, (select count(*) from clinic_reception.doctor_agreements where workspace_id = (select ws from d_run where run = 'training')), 'agreements', null
union all select 'counts', 'training', null, (select count(*) from clinic_reception.workspaces where training), 'training spaces (incl. archived)', null;
select run, fn, calls, total_ms, self_ms from (select *, row_number() over (partition by run order by self_ms desc) rn from d_fn) x where rn <= 25 order by run, self_ms desc;
rollback;
