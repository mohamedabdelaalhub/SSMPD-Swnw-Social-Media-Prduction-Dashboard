-- Rollback of 20261216120000_lock_definer_execute_anon.sql: re-grants exactly the EXECUTE that was revoked (PUBLIC / anon) and puts the
-- default privileges of postgres back. The explicit authenticated / service_role grants it added stay (they only restate access those roles
-- already had through PUBLIC). Grants only; no data changes.
begin;
do $$
declare r record;
begin
  if to_regclass('public.security_grant_saved') is null then return; end if;
  for r in select obj, grantee from public.security_grant_saved
            where migration = '20261216120000' and privilege = 'EXECUTE' and obj not like 'default:%' loop
    continue when to_regprocedure(r.obj) is null;
    execute format('grant execute on function %s to %s', r.obj, case when r.grantee = 'public' then 'public' else quote_ident(r.grantee) end);
  end loop;
  for r in select obj, grantee, privilege from public.security_grant_saved where migration = '20261216120000' and obj like 'default:%' loop
    if r.obj = 'default:*' and r.privilege = 'EXECUTE' then
      execute format('alter default privileges for role postgres grant execute on functions to %s', case when r.grantee = 'public' then 'public' else quote_ident(r.grantee) end);
    elsif r.obj = 'default:*' and r.privilege = 'NOT_BEFORE' then
      execute format('alter default privileges for role postgres revoke execute on functions from %I', r.grantee);
    elsif r.privilege = 'EXECUTE' then
      execute format('alter default privileges for role postgres in schema %s grant execute on functions to %s', substr(r.obj, 9),
                     case when r.grantee = 'public' then 'public' else quote_ident(r.grantee) end);
    end if;
  end loop;
  delete from public.security_grant_saved where migration = '20261216120000';
  if not exists (select 1 from public.security_grant_saved) then drop table public.security_grant_saved; end if;
end $$;
commit;
