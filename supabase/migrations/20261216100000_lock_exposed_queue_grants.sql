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
begin;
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

commit;
