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
begin;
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

commit;
