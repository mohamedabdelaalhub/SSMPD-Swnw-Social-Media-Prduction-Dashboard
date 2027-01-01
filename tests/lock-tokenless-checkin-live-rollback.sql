-- Live dry-run of 20261216700000_lock_tokenless_checkin.sql. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept.
-- Output: ONE table, FAILURES FIRST, result PASS / FAIL first, 'actual' cut at 150 characters.
--   L1 anon cannot execute the 4 functions   L2 authenticated / service_role keep exactly what they had
--   L3 the token pages stay open to anon (checkin_public, the two *_screen, display_qr_rotate, my_turn, queue_display)
--   L4 anon calling the tokenless phone search → permission denied   L5 anon calling the screen search with a random token → its own answer
--   L6 every revoked grant is saved for the rollback   L7 anon-executable definer functions: before → after
begin;
savepoint tc_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table pre as
  select x.sig, to_regprocedure(x.sig) oid, has_function_privilege('authenticated', to_regprocedure(x.sig), 'EXECUTE') auth_x,
         has_function_privilege('service_role', to_regprocedure(x.sig), 'EXECUTE') svc_x
    from unnest(array['public.clinic_reception_checkin_candidates(text,double precision,double precision,double precision)',
                      'public.clinic_reception_checkin_static(uuid,text,double precision,double precision,double precision)',
                      'public.set_brand_logo(text,text,text,text)', 'public.set_brand_logo(text,text,text)']) x(sig)
   where to_regprocedure(x.sig) is not null;
create temp table pre_n as
  select count(*) cnt from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where p.prosecdef and (ns.nspname in ('public', 'legacy_dashboard') or ns.nspname like 'clinic\_%') and has_function_privilege('anon', p.oid, 'EXECUTE');
-- >>> BEGIN migration body <<<
-- 20261216700000 SECURITY follow-up of 20261216120000 (main chat 9 review of the 26 anon-executable definers, 2026-12-16):
--   * public.clinic_reception_checkin_candidates(phone, lat, lng, accuracy) and public.clinic_reception_checkin_static(appointment, phone, lat,
--     lng, accuracy) take NO token: anyone with a phone number could learn that person's appointment today (time, doctor, service) and
--     check them in; the location check uses coordinates the caller sends. Every link the dashboard makes carries a token: the reception
--     screen QR (?screen=…, the *_screen variants) and the booking link (?token=…, checkin_public). patient-checkin.html opened with NO
--     token now asks for the screen QR or the booking link instead of a phone form.
--   * public.set_brand_logo (4 arguments) and its old 3-argument wrapper: super admin only inside, never needed by anon; anon reached the
--     4-argument one only through the wrapper (an invoker function executable by PUBLIC).
-- anon / PUBLIC lose EXECUTE on these four; authenticated and service_role keep exactly what they had (explicit grants first, so revoking
-- PUBLIC changes nothing for staff). Every revoked grant is saved in public.security_grant_saved for the rollback. Bodies untouched.
-- What stops working: a patient opening patient-checkin.html with no link (the bare page) can no longer search by phone (owner rule 11:
-- listed in the PR under «اللي اتشال»; needs the owner's word). Nothing else is removed.
-- Rollback: supabase/rollbacks/20261216700000_lock_tokenless_checkin.rollback.sql
-- Live dry-run (rolled back): tests/lock-tokenless-checkin-live-rollback.sql   PGlite: tests/lock-tokenless-checkin-sql.cjs
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.security_grant_saved') is null then raise exception 'apply 20261216120000 first'; end if;
  if exists (select 1 from public.security_grant_saved where migration = '20261216700000') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

do $$
declare f text; v_oid regprocedure;
begin
  foreach f in array array[
    'public.clinic_reception_checkin_candidates(text,double precision,double precision,double precision)',
    'public.clinic_reception_checkin_static(uuid,text,double precision,double precision,double precision)',
    'public.set_brand_logo(text,text,text,text)',
    'public.set_brand_logo(text,text,text)'] loop
    v_oid := to_regprocedure(f);
    continue when v_oid is null;   -- a signature that does not exist on this server: nothing to close
    insert into public.security_grant_saved(migration, obj, grantee, privilege)
      select '20261216700000', f, case when a.grantee = 0 then 'public' else a.grantee::regrole::text end, 'EXECUTE'
        from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
       where p.oid = v_oid and a.privilege_type = 'EXECUTE' and (a.grantee = 0 or a.grantee = 'anon'::regrole)
      on conflict do nothing;
    if has_function_privilege('authenticated', v_oid, 'EXECUTE') then execute format('grant execute on function %s to authenticated', f); end if;
    if has_function_privilege('service_role', v_oid, 'EXECUTE') then execute format('grant execute on function %s to service_role', f); end if;
    execute format('revoke execute on function %s from public, anon', f);
  end loop;
end $$;
-- >>> END migration body <<<
create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare bad text; err text; n int; n0 int;
begin
  select count(*) || ': ' || string_agg(sig, ', ') into bad from pre where has_function_privilege('anon', pre.oid, 'EXECUTE');
  insert into dry values ('L1 anon closed on the 4', 'anon ✗ on each (' || (select count(*) from pre) || ' present)', coalesce(bad, 'all closed'), bad is null);
  select count(*) || ': ' || string_agg(sig, ', ') into bad from pre
   where auth_x <> has_function_privilege('authenticated', pre.oid, 'EXECUTE') or svc_x <> has_function_privilege('service_role', pre.oid, 'EXECUTE');
  insert into dry values ('L2 staff / service unchanged', 'same as before', coalesce(bad, 'same'), bad is null);
  select count(*) || ': ' || string_agg(x, ', ') into bad from unnest(array[
      'public.clinic_reception_checkin_public(uuid,double precision,double precision,double precision)',
      'public.clinic_reception_checkin_candidates_screen(uuid,text,double precision,double precision,double precision)',
      'public.clinic_reception_checkin_static_screen(uuid,uuid,text,double precision,double precision,double precision)',
      'public.clinic_reception_display_qr_rotate(uuid)', 'public.clinic_reception_my_turn(uuid)', 'public.clinic_reception_queue_display(uuid)']) x
   where to_regprocedure(x) is not null and not has_function_privilege('anon', x, 'EXECUTE');
  insert into dry values ('L3 token pages still open', 'anon ✓ on each', coalesce(bad, 'all open'), bad is null);
  begin
    execute 'set local role anon';
    perform public.clinic_reception_checkin_candidates('01000000000', 30.0, 31.0, 10.0);
    execute 'reset role'; err := 'EXECUTED';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('L4 anon tokenless search refused', 'permission denied', err, err like '%permission denied%');
  begin
    execute 'set local role anon';
    perform public.clinic_reception_checkin_candidates_screen(gen_random_uuid(), '01000000000', 30.0, 31.0, 10.0);
    execute 'reset role'; err := 'ok';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('L5 anon screen search still runs', 'its own answer, not «permission denied»', err, err not like '%permission denied%');
  select count(distinct obj) into n from public.security_grant_saved where migration = '20261216700000';
  insert into dry values ('L6 revoked grants saved', '= functions closed', n || ' saved of ' || (select count(*) from pre), n = (select count(*) from pre));
  select pre_n.cnt into n0 from pre_n;
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where p.prosecdef and (ns.nspname in ('public', 'legacy_dashboard') or ns.nspname like 'clinic\_%') and has_function_privilege('anon', p.oid, 'EXECUTE');
  insert into dry values ('L7 anon definers before → after', 'goes down', n0 || ' → ' || n, n < n0);
end $t$;
select case when ok then 'PASS' else 'FAIL' end result, step, left(actual, 150) actual, left(expected, 60) expected from dry order by ok, step;
rollback;
