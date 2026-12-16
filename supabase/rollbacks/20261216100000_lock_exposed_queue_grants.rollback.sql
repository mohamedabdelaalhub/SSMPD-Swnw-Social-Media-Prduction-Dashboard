-- Rollback of 20261216100000_lock_exposed_queue_grants.sql: re-grants exactly the privileges saved before the revoke (grants only; no data changes).
-- Run as supabase_admin, like the migration (the net / hooks grants belong to their owner).
begin;
do $$
declare r record;
begin
  if to_regclass('public.security_grant_saved') is null then return; end if;
  if to_regclass('net.http_request_queue') is not null then
    execute 'revoke select (id) on net.http_request_queue from anon, authenticated';   -- the column grant this migration may have added
  end if;
  for r in select obj, grantee, privilege from public.security_grant_saved where migration = '20261216100000' loop
    continue when to_regclass(r.obj) is null;
    execute format('grant %s on %s to %s', r.privilege, r.obj, case when r.grantee = 'public' then 'public' else quote_ident(r.grantee) end);
  end loop;
  delete from public.security_grant_saved where migration = '20261216100000';
  if not exists (select 1 from public.security_grant_saved) then drop table public.security_grant_saved; end if;
end $$;
commit;
