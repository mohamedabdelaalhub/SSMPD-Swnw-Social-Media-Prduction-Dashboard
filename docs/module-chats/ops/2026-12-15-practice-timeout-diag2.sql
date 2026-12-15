-- DIAGNOSTIC 2 (ends in ROLLBACK) — «وضع التجربة» timeout. Run as postgres. Prints:
--  (a) statement_timeout / lock_timeout of the API roles (rolconfig + pg_db_role_setting);
--  (b) training spaces: when each was created, by whom (audit 'training_reset' rows today), and the nightly cron runs;
--  (c) as the first active super admin under SET LOCAL ROLE authenticated (the app's real path, with the app role's own
--      statement_timeout applied): time of clinic_reception_training('open'), clinic_reception_snapshot(training, today),
--      clinic_reception_workspaces(), and — the suspect — a fresh training_reset (copies the catalog; its availability insert fires
--      the HR flex trigger clinic_people.flex_on_availability → flex_refresh, which can wait on HR locks); everything rolled back.
begin;
set local statement_timeout = '120s';
create temp table x(n serial, k text, v text) on commit drop;
grant insert, select on x to authenticated; grant usage on sequence x_n_seq to authenticated;

insert into x(k, v) select 'a role ' || rolname, coalesce(array_to_string(rolconfig, ' '), '-') from pg_roles where rolname in ('anon', 'authenticated', 'authenticator', 'service_role', 'postgres');
insert into x(k, v) select 'a db_role_setting ' || coalesce(r.rolname, '*'), array_to_string(s.setconfig, ' ') from pg_db_role_setting s left join pg_roles r on r.oid = s.setrole;
insert into x(k, v) select 'b training space', w.id || ' created ' || to_char(w.created_at at time zone 'Africa/Cairo', 'MM-DD HH24:MI:SS') || ' archived ' || coalesce(to_char(w.training_archived_at at time zone 'Africa/Cairo', 'MM-DD HH24:MI:SS'), '-')
  from clinic_reception.workspaces w where w.training order by w.created_at desc limit 6;
insert into x(k, v) select 'b reset audit', to_char(a.created_at at time zone 'Africa/Cairo', 'MM-DD HH24:MI:SS') || ' by ' || coalesce(a.detail->>'by', 'nightly/first open')
  from clinic_reception.audit a where a.action = 'training_reset' and a.created_at > now() - interval '2 days' order by a.created_at desc limit 10;
do $$ begin
  if to_regclass('cron.job_run_details') is not null then
    insert into x(k, v) select 'b cron run', to_char(d.start_time at time zone 'Africa/Cairo', 'MM-DD HH24:MI:SS') || ' ' || d.status || ' ' || round(extract(epoch from d.end_time - d.start_time)) || 's ' || left(coalesce(d.return_message, ''), 80)
      from cron.job_run_details d join cron.job j on j.jobid = d.jobid where j.jobname = 'ssmpd-training-nightly' order by d.start_time desc limit 3;
  end if;
end $$;
insert into x(k, v) select 'b catalog size', (select count(*) from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live' where s.active) || ' live services, '
  || (select count(*) from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' where p.active) || ' live doctors, flex links ' || (select count(*) from clinic_people.flex_links);

do $$
declare su uuid; t uuid; t0 timestamptz; r jsonb; e text; tmo text;
begin
  select xr_a.user_id into su from public.admins xr_a where xr_a.active and xr_a.user_id is not null and xr_a.role = 'super_admin' order by xr_a.created_at limit 1;
  select coalesce((select substring(c from 'statement_timeout=(.*)') from pg_roles, unnest(rolconfig) c where rolname = 'authenticated' and c like 'statement_timeout=%'), '8s') into tmo;
  insert into x(k, v) values ('c app statement_timeout used', tmo);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su::text, true);
  perform set_config('statement_timeout', tmo, true);
  set local role authenticated;
  t0 := clock_timestamp(); e := null; begin r := public.clinic_reception_training('open'); t := (r->>'workspace_id')::uuid; exception when others then e := left(sqlstate || ' ' || sqlerrm, 160); end;
  insert into x(k, v) values ('c open', round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms ' || coalesce(e, 'ok ' || t));
  t0 := clock_timestamp(); e := null; begin r := public.clinic_reception_snapshot(t, (now() at time zone 'Africa/Cairo')::date, (now() at time zone 'Africa/Cairo')::date); exception when others then e := left(sqlstate || ' ' || sqlerrm, 160); end;
  insert into x(k, v) values ('c snapshot(training)', round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms ' || coalesce(e, 'ok ' || length(r::text) / 1024 || ' KB'));
  t0 := clock_timestamp(); e := null; begin r := public.clinic_reception_workspaces(); exception when others then e := left(sqlstate || ' ' || sqlerrm, 160); end;
  insert into x(k, v) values ('c workspaces()', round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms ' || coalesce(e, 'ok'));
  reset role;
  perform set_config('statement_timeout', '120s', true);
  t0 := clock_timestamp(); e := null; begin perform clinic_reception.training_reset(public.default_branch_id(), null); exception when others then e := left(sqlstate || ' ' || sqlerrm, 160); end;
  insert into x(k, v) values ('c training_reset (as postgres, no timeout)', round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms ' || coalesce(e, 'ok'));
end $$;
select n, k, v from x order by n;
rollback;
