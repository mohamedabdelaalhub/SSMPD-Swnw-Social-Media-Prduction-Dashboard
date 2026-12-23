-- READ-ONLY. Where the time goes inside the reception snapshot. Plans, times, sizes, function text. No lock on the workspace row, no full snapshot
-- call except part 4 (key names and byte sizes only; skip it if reception is busy). No patient or staff data is printed.
begin transaction read only;
set local statement_timeout = '30s';
select version(), current_setting('jit') jit, current_setting('jit_above_cost') jit_above_cost, current_setting('work_mem') work_mem;
select set_config('sn.ws', (select w.id::text from clinic_reception.workspaces w where w.mode = 'live' order by (select count(*) from clinic_reception.appointments a where a.workspace_id = w.id) desc limit 1), true) is not null as ws_found;

-- 1) attended_package_visits (layer snapshot_before_split_receipt, 659 ms self): as it runs, then without JIT
explain (analyze, buffers, settings) select coalesce(jsonb_object_agg(package_id, visits), '{}'::jsonb) from (
  select a.package_id, jsonb_agg(distinct a.package_visit_no) visits from clinic_reception.appointments a join clinic_reception.visits v on v.appointment_id = a.id
   where a.workspace_id = current_setting('sn.ws')::uuid and a.package_id is not null and a.status in ('arrived', 'completed') group by a.package_id) attended;
set local jit = off;
explain (analyze, buffers) select coalesce(jsonb_object_agg(package_id, visits), '{}'::jsonb) from (
  select a.package_id, jsonb_agg(distinct a.package_visit_no) visits from clinic_reception.appointments a join clinic_reception.visits v on v.appointment_id = a.id
   where a.workspace_id = current_setting('sn.ws')::uuid and a.package_id is not null and a.status in ('arrived', 'completed') group by a.package_id) attended;
set local jit = on;

-- 2) the doctors' allowed services (layer snapshot_before_closures, 684 ms self): rows, and the cost of each helper on its own
select count(*) scope_rows, count(distinct s.provider_id) doctors from clinic_reception.provider_service_scopes s join clinic_reception.providers p on p.id = s.provider_id and p.workspace_id = current_setting('sn.ws')::uuid;
explain (analyze, buffers) select count(*) from clinic_reception.provider_service_scopes s join clinic_reception.providers p on p.id = s.provider_id and p.workspace_id = current_setting('sn.ws')::uuid
  left join lateral (select x.department, x.name, x.active from clinic_reception.services x where x.workspace_id = p.workspace_id and x.code = s.service_code order by x.active desc, x.version desc limit 1) sv on true where sv.department is not null;
explain (analyze) select count(*) from clinic_reception.provider_service_scopes s cross join lateral (select clinic_reception.provider_restricted_departments(s.provider_id) r offset 0) q where q.r is not null;
explain (analyze) select count(*) from clinic_reception.services s where s.active and s.workspace_id = current_setting('sn.ws')::uuid and clinic_reception.is_basic_service(s.department, s.name);

-- 3) the live text of every layer of the snapshot, outermost first (the design must be anchored on it)
with recursive chain(oid, depth) as (
  select to_regprocedure('public.clinic_reception_snapshot(uuid,date,date)')::oid, 0
  union
  select f.oid, c.depth + 1 from chain c join pg_proc p on p.oid = c.oid join pg_proc f on f.prorettype = 'jsonb'::regtype and f.oid <> p.oid
    and pg_get_function_identity_arguments(f.oid) ~ '^p_workspace uuid, p_from date, p_to date' and f.proname ~ 'snapshot'
    join pg_namespace n on n.oid = f.pronamespace
   where c.depth < 60 and p.prosrc ~ ('\m' || n.nspname || '\.' || f.proname || '\('))
select c.depth, c.oid::regprocedure::text fn, md5(p.prosrc) body_md5, p.provolatile, p.prosrc from (select oid, min(depth) depth from chain group by oid) c join pg_proc p on p.oid = c.oid order by 1, 2;
rollback;
-- 4) key names and sizes: run as the reception member used for your profile, for one day, in your own rolled-back profile transaction:
--    select key, jsonb_typeof(value) t, case when jsonb_typeof(value) = 'array' then jsonb_array_length(value) end n, length(value::text) bytes from jsonb_each(<snapshot>) order by bytes desc;
