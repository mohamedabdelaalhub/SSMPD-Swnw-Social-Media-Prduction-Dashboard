-- Live dry-run of 20261216100000_lock_exposed_queue_grants.sql (security (ii): pg_net queue / responses, webhooks hooks, insurance-plan tables).
-- ONE transaction ending in ROLLBACK, run as supabase_admin (psql -U supabase_admin, like the migration); nothing is kept. No request is ever sent: a row enqueued inside this transaction is never
-- committed, so pg_net never sees it. Output: ONE table, FAILURES FIRST, result PASS / FAIL in the first column, 'actual' cut at 70 characters.
--   Q1 queue / responses / hooks: anon + authenticated read / change nothing   Q2 INSERT kept where it was granted before
--   Q3 a signed-in user can still enqueue through net.http_post (database triggers keep working)   Q4 the headers column is not readable
--   I1 insurance tables: nothing for public / anon / authenticated   I2 service_role unchanged   I3 no invoker function / view reads them
--   S1 the saved-grant table is internal and owned by postgres   S2 every grant was saved (rollback has what it needs)
begin;
savepoint lq_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
-- >>> BEGIN migration body <<<
-- 20261216100000 SECURITY (ii): close client-role grants on tables that have no RLS or no client use (live ACL check 2026-12-15, main chat 9;
-- owner «صلح نقاط الأمان»). Spec: swnw-agent-exchange to-muse/2026-12-16-live-checks.md (B3, B5).
--   1) net.http_request_queue, net._http_response, supabase_functions.hooks — no RLS; anon + authenticated could SELECT them. The queue briefly holds
--      the outgoing request headers (including the scheduled-tasks header) until pg_net sends them. Every privilege EXCEPT INSERT is revoked from
--      public / anon / authenticated, so a database trigger that enqueues a request as the signed-in user keeps working. When net.http_post is NOT
--      security definer it returns the new row id (RETURNING), so the roles that keep INSERT get SELECT on the id column only.
--   2) public.insurance_plans, public.insurance_plan_service_rules — anon + authenticated had ALL (incl. TRUNCATE, which RLS does not cover). RLS is
--      on with no permissive policy, so clients already read nothing; access is through SECURITY DEFINER RPCs and the service-role Edge Function
--      (patients-create). Everything is revoked from public / anon / authenticated; service_role keeps what it has.
-- Nothing removed: no table, row, policy, function or column is dropped or changed — grants only. Idempotent (safe to run twice).
-- APPLY AS supabase_admin (psql -U supabase_admin): the net / hooks grants were made by their owner (the extension owner), and only the owner
-- or a superuser can revoke them — run as plain postgres the revokes only warn «no privileges could be revoked». The guard below refuses
-- (nothing applied) when the current role cannot revoke them. The saved-grant table is handed to postgres so later files can use it.
-- Rollback: supabase/rollbacks/20261216100000_lock_exposed_queue_grants.rollback.sql (restores the grants exactly as before, saved below).
-- Live dry-run (rolled back): tests/lock-exposed-queue-grants-live-rollback.sql   PGlite: tests/lock-exposed-queue-grants-sql.cjs
set local lock_timeout = '5s';

do $$
declare t text; o regrole;
begin
  if to_regclass('public.insurance_plans') is null or to_regclass('public.insurance_plan_service_rules') is null then
    raise exception 'insurance plan tables missing — check the order'; end if;
  foreach t in array array['net.http_request_queue', 'net._http_response', 'supabase_functions.hooks', 'public.insurance_plans', 'public.insurance_plan_service_rules'] loop
    continue when to_regclass(t) is null;
    select c.relowner::regrole into o from pg_class c where c.oid = t::regclass;
    if not (select r.rolsuper from pg_roles r where r.rolname = current_user) and not pg_has_role(current_user, o, 'USAGE') then
      raise exception '% is owned by %: apply this file as that role or a superuser (psql -U supabase_admin) — nothing applied', t, o; end if;
  end loop;
end $$;

-- the grants as they were, once (the rollback re-grants exactly these)
create table if not exists public.security_grant_saved(
  migration text not null, obj text not null, grantee text not null, privilege text not null, col text not null default '',
  saved_at timestamptz not null default now(), primary key (migration, obj, grantee, privilege, col));
alter table public.security_grant_saved enable row level security;
revoke all on public.security_grant_saved from public, anon, authenticated;
do $$ begin
  if (select c.relowner from pg_class c where c.oid = 'public.security_grant_saved'::regclass) <> 'postgres'::regrole then
    alter table public.security_grant_saved owner to postgres; end if;
end $$;

do $$
declare t text; r record;
  v_tables text[] := array['net.http_request_queue', 'net._http_response', 'supabase_functions.hooks',
                           'public.insurance_plans', 'public.insurance_plan_service_rules'];
  v_keep_insert boolean; v_post_definer boolean;
begin
  v_post_definer := coalesce((select bool_and(p.prosecdef) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                               where n.nspname = 'net' and p.proname in ('http_post', 'http_get')), true);
  foreach t in array v_tables loop
    continue when to_regclass(t) is null;   -- pg_net / webhooks not installed: nothing to close
    insert into public.security_grant_saved(migration, obj, grantee, privilege)
      select '20261216100000', t, case when a.grantee = 0 then 'public' else a.grantee::regrole::text end, a.privilege_type
        from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
       where c.oid = t::regclass and (a.grantee = 0 or a.grantee in ('anon'::regrole, 'authenticated'::regrole))
      on conflict do nothing;
    v_keep_insert := t in ('net.http_request_queue', 'net._http_response', 'supabase_functions.hooks');
    if v_keep_insert then
      execute format('revoke select, update, delete, truncate, references, trigger on %s from public, anon, authenticated', t);
      if t = 'net.http_request_queue' and not v_post_definer then
        for r in select x.rol from unnest(array['anon', 'authenticated']) x(rol) where has_table_privilege(x.rol, t, 'INSERT') loop
          execute format('grant select (id) on %s to %I', t, r.rol);
        end loop;
      end if;
    else
      execute format('revoke all on %s from public, anon, authenticated', t);
    end if;
  end loop;
end $$;
-- >>> END migration body <<<
create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare bad text; n int; err text; v_id bigint;
begin
  select count(*) || ': ' || string_agg(y.t || ':' || y.r || ':' || y.p, ', ') into bad
    from unnest(array['net.http_request_queue', 'net._http_response', 'supabase_functions.hooks']) x(t)
    cross join unnest(array['anon', 'authenticated']) x2(r) cross join unnest(array['SELECT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER']) x3(p)
    cross join lateral (select x.t, x2.r, x3.p) y(t, r, p)
   where to_regclass(x.t) is not null and has_table_privilege(x2.r, x.t, x3.p);
  insert into dry values ('Q1 queue/responses/hooks closed', 'no read / change for anon, authenticated', coalesce(bad, 'all closed'), bad is null);
  select string_agg(s.obj || ':' || s.grantee, ', ') into bad from public.security_grant_saved s
   where s.migration = '20261216100000' and s.privilege = 'INSERT' and s.grantee in ('anon', 'authenticated')
     and s.obj in ('net.http_request_queue', 'net._http_response', 'supabase_functions.hooks') and not has_table_privilege(s.grantee, s.obj, 'INSERT');
  insert into dry values ('Q2 INSERT kept where granted', 'unchanged', coalesce(bad, 'kept'), bad is null);
  if to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is not null and has_function_privilege('authenticated', 'net.http_post(text,jsonb,jsonb,jsonb,integer)', 'execute') then
    begin
      execute 'set local role authenticated';
      select net.http_post(url := 'http://127.0.0.1:9/security-dry-run', body := '{}'::jsonb) into v_id;
      execute 'reset role'; err := null;
    exception when others then execute 'reset role'; err := sqlerrm; end;
    insert into dry values ('Q3 enqueue as authenticated', 'works (row rolled back, never sent)', coalesce(err, 'request id ' || v_id), err is null);
  else
    insert into dry values ('Q3 enqueue as authenticated', 'info: authenticated cannot call net.http_post (unchanged by this migration)', 'not callable before either', true);
  end if;
  begin
    execute 'set local role authenticated';
    perform headers from net.http_request_queue limit 1;
    execute 'reset role'; err := 'READABLE';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('Q4 queue headers not readable', 'permission denied', err, err like '%permission denied%');
  select count(*) || ': ' || string_agg(y.t || ':' || y.r || ':' || y.p, ', ') into bad
    from unnest(array['public.insurance_plans', 'public.insurance_plan_service_rules']) x(t)
    cross join unnest(array['public', 'anon', 'authenticated']) x2(r) cross join unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']) x3(p)
    cross join lateral (select x.t, x2.r, x3.p) y(t, r, p)
   where (x2.r <> 'public' and has_table_privilege(x2.r, x.t, x3.p))
      or (x2.r = 'public' and exists (select 1 from pg_class c, aclexplode(c.relacl) a where c.oid = x.t::regclass and a.grantee = 0 and a.privilege_type = x3.p));
  insert into dry values ('I1 insurance tables closed', 'nothing for public / anon / authenticated', coalesce(bad, 'all closed'), bad is null);
  insert into dry values ('I2 service_role unchanged', 'SELECT on both tables',
    has_table_privilege('service_role', 'public.insurance_plans', 'SELECT')::text || '/' || has_table_privilege('service_role', 'public.insurance_plan_service_rules', 'SELECT')::text,
    has_table_privilege('service_role', 'public.insurance_plans', 'SELECT') and has_table_privilege('service_role', 'public.insurance_plan_service_rules', 'SELECT'));
  select count(*), string_agg(nm, ', ') into n, bad from (
    select n2.nspname || '.' || p.proname nm from pg_proc p join pg_namespace n2 on n2.oid = p.pronamespace
     where not p.prosecdef and p.prosrc ~ 'insurance_plan(s|_service_rules)' and n2.nspname not in ('pg_catalog', 'information_schema')
    union all
    select schemaname || '.' || viewname from pg_views where definition ~ 'insurance_plan(s|_service_rules)') z;
  insert into dry values ('I3 no invoker reader', '0 invoker functions / views read the tables', n || coalesce(' ' || bad, ''), n = 0);
  insert into dry values ('S1 saved grants internal', 'authenticated cannot read; owner postgres',
    has_table_privilege('authenticated', 'public.security_grant_saved', 'SELECT')::text || ' / owner ' || (select c.relowner::regrole::text from pg_class c where c.oid = 'public.security_grant_saved'::regclass),
    not has_table_privilege('authenticated', 'public.security_grant_saved', 'SELECT')
    and (select c.relowner from pg_class c where c.oid = 'public.security_grant_saved'::regclass) = 'postgres'::regrole);
  select count(*) into n from public.security_grant_saved where migration = '20261216100000';
  insert into dry values ('S2 grants saved for rollback', '> 0 rows', n::text, n > 0);
end $t$;
select case when ok then 'PASS' else 'FAIL' end result, step, left(actual, 150) actual, left(expected, 50) expected from dry order by ok, step;
rollback;
