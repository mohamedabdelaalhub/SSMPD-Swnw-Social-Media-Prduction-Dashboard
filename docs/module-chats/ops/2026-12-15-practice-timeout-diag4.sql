-- DIAGNOSTIC 4 (ROLLBACK) — the snapshot dies inside clinic_reception.today() → business_day() under the owner's 8 s limit.
-- Theory: today() is an inlinable SQL function, but business_day() and business_day_cutoff() are SECURITY DEFINER SQL functions,
-- so wherever a reception query filters rows by today() (agreements valid today, availability today, …) they run PER ROW. Every
-- training space build / reset copies ~1.4k services + their agreements + today's slots, and archived spaces are kept, so the
-- per-row cost grows with each reset (the owner reset several times today) — for EVERY workspace's snapshot, not only practice.
-- Each timed call is its own top-level DO (so the timeout restarts) and catches query_canceled (WHEN OTHERS does not catch it).
begin;
set local statement_timeout = '120s';
create temp table x(n serial, k text, v text) on commit drop;
grant insert, select on x to authenticated; grant usage on sequence x_n_seq to authenticated;

-- 1. table sizes: live workspace vs current training vs ARCHIVED training spaces
insert into x(k, v) select '1 training spaces', count(*) filter (where training_archived_at is null) || ' active, ' || count(*) filter (where training_archived_at is not null) || ' archived, newest ' ||
  to_char(max(created_at) at time zone 'Africa/Cairo', 'MM-DD HH24:MI') from clinic_reception.workspaces where training;
insert into x(k, v)
select '1 rows ' || t, 'live ' || live || ' · training active ' || act || ' · training archived ' || arch || ' · all ' || total
  from (
    select 'services' t, count(*) filter (where w.mode = 'live') live, count(*) filter (where w.training and w.training_archived_at is null) act,
           count(*) filter (where w.training and w.training_archived_at is not null) arch, count(*) total
      from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id
    union all select 'doctor_agreements', count(*) filter (where w.mode = 'live'), count(*) filter (where w.training and w.training_archived_at is null),
           count(*) filter (where w.training and w.training_archived_at is not null), count(*)
      from clinic_reception.doctor_agreements s join clinic_reception.workspaces w on w.id = s.workspace_id
    union all select 'availability', count(*) filter (where w.mode = 'live'), count(*) filter (where w.training and w.training_archived_at is null),
           count(*) filter (where w.training and w.training_archived_at is not null), count(*)
      from clinic_reception.availability s join clinic_reception.workspaces w on w.id = s.workspace_id
    union all select 'providers', count(*) filter (where w.mode = 'live'), count(*) filter (where w.training and w.training_archived_at is null),
           count(*) filter (where w.training and w.training_archived_at is not null), count(*)
      from clinic_reception.providers s join clinic_reception.workspaces w on w.id = s.workspace_id
    union all select 'patients', count(*) filter (where w.mode = 'live'), count(*) filter (where w.training and w.training_archived_at is null),
           count(*) filter (where w.training and w.training_archived_at is not null), count(*)
      from clinic_reception.patients s join clinic_reception.workspaces w on w.id = s.workspace_id) q;
insert into x(k, v) select '1 indexes on doctor_agreements', coalesce(string_agg(indexdef, ' | '), 'none') from pg_indexes where schemaname = 'clinic_reception' and tablename = 'doctor_agreements';
insert into x(k, v) select '1 function flags', p.oid::regprocedure || ' ' || case p.prosecdef when true then 'SECURITY DEFINER' else 'invoker' end || ' ' || p.provolatile::text || ' ' || (select l.lanname from pg_language l where l.oid = p.prolang)
  from pg_proc p where p.oid in ('clinic_reception.today()'::regprocedure, 'clinic_reception.business_day(timestamptz)'::regprocedure, 'clinic_reception.business_day_cutoff()'::regprocedure);

-- 2. per-row cost of today(): the same count with today() vs a constant date (as postgres)
do $$ declare t0 timestamptz; n bigint; d date := clinic_reception.today(); begin
  t0 := clock_timestamp(); select count(*) into n from clinic_reception.doctor_agreements a where a.valid_from <= clinic_reception.today() and a.valid_to >= clinic_reception.today();
  insert into x(k, v) values ('2 agreements valid today — with today()', n || ' rows ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms');
  t0 := clock_timestamp(); select count(*) into n from clinic_reception.doctor_agreements a where a.valid_from <= d and a.valid_to >= d;
  insert into x(k, v) values ('2 agreements valid today — with a constant', n || ' rows ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms');
end $$;

-- 3. the owner's snapshot calls, each its own statement (own timer, 30 s so we see the real time), catching query_canceled
create temp table ctx as select
  coalesce((select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' and a.name like '%عبدالعال%' order by a.created_at limit 1),
           (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.created_at limit 1)) su,
  clinic_reception.training_current(public.default_branch_id()) t,
  (select id from clinic_reception.workspaces where mode = 'live' and branch_id is not distinct from public.default_branch_id() order by created_at limit 1) live,
  (now() at time zone 'Africa/Cairo')::date as d;
grant select on ctx to authenticated;
do $$ declare c record; t0 timestamptz; r jsonb; e text; begin
  select * into c from ctx; perform set_config('request.jwt.claims', jsonb_build_object('sub', c.su, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c.su::text, true);
  set local role authenticated; perform set_config('statement_timeout', '30s', true);
  t0 := clock_timestamp(); begin r := public.clinic_reception_snapshot(c.live, c.d, c.d); exception when query_canceled or others then e := left(sqlstate || ' ' || sqlerrm, 100); end;
  reset role; insert into x(k, v) values ('3 owner snapshot(LIVE, today)', round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms ' || coalesce(e, 'ok'));
end $$;
do $$ declare c record; t0 timestamptz; r jsonb; e text; begin
  select * into c from ctx; perform set_config('request.jwt.claims', jsonb_build_object('sub', c.su, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c.su::text, true);
  set local role authenticated; perform set_config('statement_timeout', '30s', true);
  t0 := clock_timestamp(); begin r := public.clinic_reception_snapshot(c.t, c.d, c.d); exception when query_canceled or others then e := left(sqlstate || ' ' || sqlerrm, 100); end;
  reset role; insert into x(k, v) values ('3 owner snapshot(TRAINING, today)', round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms ' || coalesce(e, 'ok'));
end $$;
do $$ declare c record; t0 timestamptz; r jsonb; e text; begin
  select * into c from ctx; perform set_config('request.jwt.claims', jsonb_build_object('sub', c.su, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c.su::text, true);
  set local role authenticated; perform set_config('statement_timeout', '30s', true);
  t0 := clock_timestamp(); begin r := public.clinic_reception_snapshot(c.t, c.d - 3, c.d + 3); exception when query_canceled or others then e := left(sqlstate || ' ' || sqlerrm, 100); end;
  reset role; insert into x(k, v) values ('3 owner snapshot(TRAINING, week)', round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms ' || coalesce(e, 'ok'));
end $$;
select n, k, v from x order by n;
rollback;
