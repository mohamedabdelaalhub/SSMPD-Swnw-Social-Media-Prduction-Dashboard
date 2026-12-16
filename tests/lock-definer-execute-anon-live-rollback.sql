-- Live dry-run of 20261216120000_lock_definer_execute_anon.sql (security (i): anon loses EXECUTE on SECURITY DEFINER functions except the
-- public token pages and what anon really needs). ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. Output: ONE table,
-- FAILURES FIRST, result PASS / FAIL in the first column, 'actual' cut at 70 characters.
--   D1 anon-executable definer functions: before → after (info + must go down)   D2 no function lost authenticated / service_role access
--   D3 every public token page still open to anon   D4 every definer named in an anon / PUBLIC RLS policy that anon could run before is still open
--   D5 anon calls a public page with a random token → its own answer, not «permission denied»
--   D6 every revoked function is really closed for anon   D7 a plain reception account still runs a dashboard RPC (its own error, not permission)
--   D8 a NEW function: anon ✗, authenticated ✓, service_role ✓   D9 every revoked grant is saved for the rollback
--   D10 the 10 busiest staff RPCs of the gateway scan: authenticated (and service_role for the cron pair) can still execute every overload
--   D11 a plain reception account calls my_admin_id() as authenticated → its own admin id
begin;
savepoint da_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table pre as
  select p.oid, p.oid::regprocedure::text sig, has_function_privilege('anon', p.oid, 'EXECUTE') anon_x,
         has_function_privilege('authenticated', p.oid, 'EXECUTE') auth_x, has_function_privilege('service_role', p.oid, 'EXECUTE') svc_x
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where p.prosecdef and p.prokind = 'f' and (n.nspname in ('public', 'legacy_dashboard') or n.nspname like 'clinic\_%');
-- >>> BEGIN migration body <<<
-- 20261216120000 SECURITY (i): anon (anyone with the public key, no login) loses EXECUTE on every SECURITY DEFINER function except the
-- public token pages (owner «صلح نقاط الأمان», main chat 9, 2026-12-16; live ACL check 2026-12-15: 338 definer functions executable by anon,
-- the intended list is the class-C public pages of 20261125170000 / 20261125180000). Root cause: Postgres gives EXECUTE to PUBLIC on every new
-- function and pg_default_acl on schema public adds anon — 20261125170000 left the default as «a separate decision»; this is that decision.
--   1) Scope: SECURITY DEFINER functions in public, legacy_dashboard and every clinic_* schema that anon can execute today.
--   2) Kept for anon (computed here, nothing guessed):
--        a) the public token pages (class C below, exact signatures);
--        b) every definer function named in an RLS policy that applies to anon or PUBLIC (a policy calls it as the reading role);
--        c) every definer function named in a column default of a table anon may INSERT into;
--        d) every definer function named in the body of a NON-definer function anon can execute (it runs as anon and calls it);
--        e) v_seen: RPCs a caller WITHOUT a login needs. Gateway scan 2026-12-16 (supabase-envoy; the log keeps only ~13 h, so «not seen»
--           proves nothing and nothing is closed because of it): 44 anon-executable definers were called, all from signed-in staff pages or
--           from servers with the service-role key / a user token (digital-chat-reply cron, claude-automation, staff-profile-photo,
--           patient-verification-review, video worker — checked in the code); the public pages call only class-C functions. So v_seen is
--           empty; a) – d) carry everything anon needs.
--   3) Everything else: authenticated and service_role get an EXPLICIT grant when they could execute it before (so revoking PUBLIC changes
--      nothing for signed-in users — narrowing authenticated is phase 2, not here), then EXECUTE is revoked from PUBLIC and anon.
--   4) Defaults for new functions created by postgres: no PUBLIC, no anon; authenticated + service_role keep getting EXECUTE (so a future
--      migration that forgets a grant breaks nothing for staff, and never opens a function to anon). Previous defaults are saved.
-- Trigger functions are included: EXECUTE on a trigger function is checked only at CREATE TRIGGER, never when the trigger fires.
-- Nothing removed: grants only; no function body, table or row changes. Every revoked grant is saved in public.security_grant_saved.
-- Rollback: supabase/rollbacks/20261216120000_lock_definer_execute_anon.rollback.sql (re-grants exactly what was revoked, restores defaults).
-- Live dry-run (rolled back): tests/lock-definer-execute-anon-live-rollback.sql   PGlite: tests/lock-definer-execute-anon-sql.cjs
-- CI guard for new migrations: tests/definer-grant-decision-guard.mjs
set local lock_timeout = '5s';

create table if not exists public.security_grant_saved(
  migration text not null, obj text not null, grantee text not null, privilege text not null, col text not null default '',
  saved_at timestamptz not null default now(), primary key (migration, obj, grantee, privilege, col));
alter table public.security_grant_saved enable row level security;
revoke all on public.security_grant_saved from public, anon, authenticated;

do $$ begin
  if exists (select 1 from public.security_grant_saved where migration = '20261216120000') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

do $$
declare
  -- a) class C: the public token pages (20261125170000 / 20261125180000), exact signatures
  v_public text[] := array[
    'public.clinic_reception_checkin_public(uuid,double precision,double precision,double precision)',
    'public.clinic_reception_checkin_static(uuid,text,double precision,double precision,double precision)',
    'public.clinic_reception_display_qr_rotate(uuid)',
    'public.clinic_reception_queue_display(uuid)',
    'public.contracting_partner_submit_referral(text,text,text,text,text,timestamp with time zone,text)',
    'public.clinic_reception_checkin_candidates(text,double precision,double precision,double precision)',
    'public.clinic_reception_checkin_candidates_screen(uuid,text,double precision,double precision,double precision)',
    'public.clinic_reception_checkin_static_screen(uuid,uuid,text,double precision,double precision,double precision)',
    'public.contracting_partner_public_profile(text)',
    'public.hub_public_cards()',
    'public.clinic_reception_my_turn(uuid)'];
  -- e) called WITHOUT a login (gateway scan 2026-12-16 + code check of every non-browser caller): none outside a) – d)
  v_seen text[] := array[]::text[];
  v_keep_names text[]; f record; n_rev int := 0; n_keep int := 0;
begin
  -- b) named in an RLS policy for anon / PUBLIC
  -- c) named in a column default of a table anon may INSERT into
  -- d) named in the body of a non-definer function anon can execute
  select coalesce(array_agg(distinct x), '{}') into v_keep_names from (
    select m[1] x from pg_policies pol,
           regexp_matches(coalesce(pol.qual, '') || ' ' || coalesce(pol.with_check, ''), '([a-z_][a-z0-9_]*)\s*\(', 'g') m
     where 'anon' = any(pol.roles) or 'public' = any(pol.roles)
    union
    select m[1] from pg_attrdef ad join pg_class c on c.oid = ad.adrelid,
           regexp_matches(pg_get_expr(ad.adbin, ad.adrelid), '([a-z_][a-z0-9_]*)\s*\(', 'g') m
     where has_table_privilege('anon', c.oid, 'INSERT')
    union
    select m[1] from pg_proc p join pg_namespace n on n.oid = p.pronamespace,
           regexp_matches(p.prosrc, '([a-z_][a-z0-9_]*)\s*\(', 'g') m
     where not p.prosecdef and p.prokind = 'f' and has_function_privilege('anon', p.oid, 'EXECUTE')
       and n.nspname not in ('pg_catalog', 'information_schema', 'extensions', 'graphql', 'graphql_public', 'pgsodium', 'vault', 'net', 'cron',
                             'auth', 'storage', 'realtime', 'supabase_functions', 'pgbouncer', 'pgtle', 'supabase_migrations')
    union
    select unnest(v_seen)) z;

  for f in
    select p.oid, format('%I.%I(%s)', n.nspname, p.proname, oidvectortypes(p.proargtypes)) sig, p.proname, n.nspname,
           has_function_privilege('authenticated', p.oid, 'EXECUTE') auth_x, has_function_privilege('service_role', p.oid, 'EXECUTE') svc_x
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where p.prosecdef and p.prokind = 'f'
       and (n.nspname in ('public', 'legacy_dashboard') or n.nspname like 'clinic\_%')
       and has_function_privilege('anon', p.oid, 'EXECUTE')
     order by 2
  loop
    if f.oid = any(array(select to_regprocedure(x) from unnest(v_public) x)) or f.proname = any(v_keep_names) then n_keep := n_keep + 1; continue; end if;
    insert into public.security_grant_saved(migration, obj, grantee, privilege)
      select '20261216120000', f.sig, case when a.grantee = 0 then 'public' else a.grantee::regrole::text end, 'EXECUTE'
        from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
       where p.oid = f.oid and a.privilege_type = 'EXECUTE' and (a.grantee = 0 or a.grantee = 'anon'::regrole)
      on conflict do nothing;
    if f.auth_x then execute format('grant execute on function %s to authenticated', f.sig); end if;
    if f.svc_x then execute format('grant execute on function %s to service_role', f.sig); end if;
    execute format('revoke execute on function %s from public, anon', f.sig);
    n_rev := n_rev + 1;
  end loop;
  raise notice 'definer functions closed for anon: %, kept for anon: %', n_rev, n_keep;
end $$;

-- 4) defaults for new functions created by postgres (saved first; the rollback puts them back)
insert into public.security_grant_saved(migration, obj, grantee, privilege)
  select '20261216120000', 'default:' || d.defaclnamespace::regnamespace::text,
         case when a.grantee = 0 then 'public' else a.grantee::regrole::text end, a.privilege_type
    from pg_default_acl d, aclexplode(d.defaclacl) a
   where d.defaclrole = 'postgres'::regrole and d.defaclobjtype = 'f' and d.defaclnamespace <> 0 and (a.grantee = 0 or a.grantee = 'anon'::regrole)
  on conflict do nothing;
-- markers: which of authenticated / service_role the GLOBAL default of postgres did NOT grant before (the rollback takes back only those)
insert into public.security_grant_saved(migration, obj, grantee, privilege)
  select '20261216120000', 'default:*', r, 'NOT_BEFORE' from unnest(array['authenticated', 'service_role']) r
   where not exists (select 1 from pg_default_acl d, aclexplode(d.defaclacl) a
                      where d.defaclrole = 'postgres'::regrole and d.defaclobjtype = 'f' and d.defaclnamespace = 0
                        and a.grantee = r::regrole and a.privilege_type = 'EXECUTE')
  on conflict do nothing;
-- the global PUBLIC grant is built in (no pg_default_acl row) unless a row for namespace 0 already says otherwise
insert into public.security_grant_saved(migration, obj, grantee, privilege)
  select '20261216120000', 'default:*', 'public', 'EXECUTE'
   where not exists (select 1 from pg_default_acl d where d.defaclrole = 'postgres'::regrole and d.defaclobjtype = 'f' and d.defaclnamespace = 0)
  on conflict do nothing;
alter default privileges for role postgres revoke execute on functions from public;
alter default privileges for role postgres grant execute on functions to authenticated, service_role;
alter default privileges for role postgres in schema public revoke execute on functions from anon;
-- >>> END migration body <<<
create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare n0 int; n1 int; bad text; err text; ws uuid; rec_admin uuid; rec_uid uuid; n int;
  v_public text[] := array[
    'public.clinic_reception_checkin_public(uuid,double precision,double precision,double precision)',
    'public.clinic_reception_checkin_static(uuid,text,double precision,double precision,double precision)',
    'public.clinic_reception_display_qr_rotate(uuid)',
    'public.clinic_reception_queue_display(uuid)',
    'public.contracting_partner_submit_referral(text,text,text,text,text,timestamp with time zone,text)',
    'public.clinic_reception_checkin_candidates(text,double precision,double precision,double precision)',
    'public.clinic_reception_checkin_candidates_screen(uuid,text,double precision,double precision,double precision)',
    'public.clinic_reception_checkin_static_screen(uuid,uuid,text,double precision,double precision,double precision)',
    'public.contracting_partner_public_profile(text)',
    'public.hub_public_cards()',
    'public.clinic_reception_my_turn(uuid)'];
begin
  select count(*) filter (where anon_x) into n0 from pre;
  select count(*) into n1 from pre where has_function_privilege('anon', pre.oid, 'EXECUTE');
  insert into dry values ('D1 anon definer count', 'goes down', n0 || ' → ' || n1, n1 < n0);
  select string_agg(sig, ', ') into bad from pre
   where (auth_x and not has_function_privilege('authenticated', pre.oid, 'EXECUTE')) or (svc_x and not has_function_privilege('service_role', pre.oid, 'EXECUTE'));
  insert into dry values ('D2 staff / service access unchanged', 'no function lost authenticated / service_role', coalesce(bad, 'none lost'), bad is null);
  select string_agg(x, ', ') into bad from unnest(v_public) x where to_regprocedure(x) is not null and not has_function_privilege('anon', x, 'EXECUTE');
  insert into dry values ('D3 public pages open', 'anon ✓ on every class-C page', coalesce(bad, 'all open'), bad is null);
  select count(distinct p.oid) || ': ' || string_agg(distinct p.oid::regprocedure::text, ', ') into bad
    from pg_policies pol, regexp_matches(coalesce(pol.qual, '') || ' ' || coalesce(pol.with_check, ''), '([a-z_][a-z0-9_]*)\s*\(', 'g') m
    join pg_proc p on p.proname = m[1]
    join pre on pre.oid = p.oid and pre.anon_x
   where ('anon' = any(pol.roles) or 'public' = any(pol.roles)) and p.prosecdef and not has_function_privilege('anon', p.oid, 'EXECUTE');
  insert into dry values ('D4 anon policy functions open', 'none of those open before got closed', coalesce(bad, 'none closed'), bad is null);
  begin
    execute 'set local role anon';
    perform public.clinic_reception_my_turn(gen_random_uuid());
    execute 'reset role'; err := 'ok';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('D5 anon public page runs', 'not «permission denied»', err, err not like '%permission denied%');
  select string_agg(s.obj, ', '), count(*) into bad, n from public.security_grant_saved s
   where s.migration = '20261216120000' and s.obj not like 'default:%' and to_regprocedure(s.obj) is not null and has_function_privilege('anon', s.obj, 'EXECUTE');
  insert into dry values ('D6 revoked = closed', 'anon ✗ on every revoked function', coalesce(bad, 'all closed'), bad is null);
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  select w.id into ws from clinic_reception.workspaces w where clinic_reception.ws_is_live(w.id) order by w.created_at, w.id limit 1;
  if rec_admin is null or ws is null then raise exception 'dry-run: no plain reception account / live workspace'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin
    execute 'set local role authenticated';
    perform public.clinic_reception_holds(ws, 'dry_run_no_such_action', '{}'::jsonb, gen_random_uuid());
    execute 'reset role'; err := 'ok';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('D7 staff RPC still runs', 'its own error, not «permission denied»', err, err not like '%permission denied%');
  create function public.zz_security_dry_run_default() returns int language sql security definer set search_path = pg_catalog as $f$ select 1 $f$;
  insert into dry values ('D8 new function defaults', 'anon ✗ · authenticated ✓ · service_role ✓',
    has_function_privilege('anon', 'public.zz_security_dry_run_default()', 'EXECUTE')::text || '/' ||
    has_function_privilege('authenticated', 'public.zz_security_dry_run_default()', 'EXECUTE')::text || '/' ||
    has_function_privilege('service_role', 'public.zz_security_dry_run_default()', 'EXECUTE')::text,
    not has_function_privilege('anon', 'public.zz_security_dry_run_default()', 'EXECUTE')
    and has_function_privilege('authenticated', 'public.zz_security_dry_run_default()', 'EXECUTE')
    and has_function_privilege('service_role', 'public.zz_security_dry_run_default()', 'EXECUTE'));
  select string_agg(p.oid::regprocedure::text, ', ') into bad from pg_proc p join pg_namespace n2 on n2.oid = p.pronamespace
   where n2.nspname = 'public' and p.proname in ('clinic_reception_workspaces', 'inventory_supply_my_access', 'my_admin_id', 'personal_home_rating_queue',
         'staff_photo_allowed', 'can_access_leads', 'operations_home_snapshot', 'psychology_snapshot', 'task_add_comment_to', 'save_private_carousel')
     and exists (select 1 from pre where pre.oid = p.oid and pre.auth_x) and not has_function_privilege('authenticated', p.oid, 'EXECUTE');
  select coalesce(bad || '; ', '') || coalesce(string_agg(p.oid::regprocedure::text, ', '), '') into bad from pg_proc p join pg_namespace n2 on n2.oid = p.pronamespace
   where n2.nspname = 'public' and p.proname in ('digital_chat_cron_token_valid', 'digital_chat_claim_due')
     and exists (select 1 from pre where pre.oid = p.oid and pre.svc_x) and not has_function_privilege('service_role', p.oid, 'EXECUTE');
  insert into dry values ('D10 busiest staff RPCs open to staff', 'authenticated ✓ (cron pair: service_role ✓)', coalesce(nullif(bad, ''), 'all open'), coalesce(bad, '') = '');
  begin
    execute 'set local role authenticated';
    select public.my_admin_id()::text into err;
    execute 'reset role';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('D11 staff call my_admin_id()', 'the plain reception admin id', case when err = rec_admin::text then 'same id' else left(err, 60) end, err = rec_admin::text);
  select count(distinct obj) into n from public.security_grant_saved where migration = '20261216120000' and obj not like 'default:%';
  insert into dry values ('D9 revoked grants saved', '= functions closed (D1 drop)', n || ' saved, ' || (n0 - n1) || ' closed', n = n0 - n1);
end $t$;
select case when ok then 'PASS' else 'FAIL' end result, step, left(actual, 150) actual, left(expected, 50) expected from dry order by ok, step;
rollback;
