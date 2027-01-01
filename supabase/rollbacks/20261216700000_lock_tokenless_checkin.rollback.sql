-- Rollback of 20261216700000_lock_tokenless_checkin.sql: re-grants exactly the EXECUTE that was revoked (PUBLIC / anon). The explicit
-- authenticated / service_role grants stay (they restate access those roles already had). Grants only; no data changes.
begin;
do $$
declare r record;
begin
  if to_regclass('public.security_grant_saved') is null then return; end if;
  for r in select obj, grantee from public.security_grant_saved where migration = '20261216700000' and privilege = 'EXECUTE' loop
    continue when to_regprocedure(r.obj) is null;
    execute format('grant execute on function %s to %s', r.obj, case when r.grantee = 'public' then 'public' else quote_ident(r.grantee) end);
  end loop;
  delete from public.security_grant_saved where migration = '20261216700000';
end $$;
commit;
