-- Run as a superuser on ssmpd_dryrun right after each restore of the copy (add it to the step that refreshes the copy,
-- e.g. swnw-db-restore-test keeping its restored database as ssmpd_dryrun instead of dropping it).
-- It makes the copy safe for chats' dry runs: no way out of the server, no secrets, and the dryrun_runner role.
\set ON_ERROR_STOP 1
do $$ begin
  if current_database() <> 'ssmpd_dryrun' then raise exception 'after-restore.sql is only for ssmpd_dryrun, not %', current_database(); end if;
end $$;

-- 1. the role (cluster-wide; created once, attributes re-asserted every time)
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'dryrun_runner') then create role dryrun_runner login; end if;
end $$;
alter role dryrun_runner nosuperuser nocreatedb nocreaterole noreplication bypassrls connection limit 3;
revoke connect on database ssmpd_dryrun from public;  -- (the copy only: nobody else needs it)
grant connect, temporary on database ssmpd_dryrun to dryrun_runner;
-- read/write every table like the tests' «postgres» does (no superuser, so no COPY PROGRAM / server files / SET ROLE to
-- a superuser), and act as the app roles the tests switch to
grant pg_read_all_data, pg_write_all_data to dryrun_runner;
do $$ declare r text; begin
  foreach r in array array['authenticated','anon','service_role'] loop
    if exists (select 1 from pg_roles where rolname = r) then execute format('grant %I to dryrun_runner', r); end if;
  end loop;
end $$;
grant usage on all sequences in schema public to dryrun_runner;
-- dryrun_runner must never reach production. Roles are cluster-wide and PUBLIC may connect to the production database, so
-- add ONE line at the top of pg_hba.conf (root, once):  local  <prod db>  dryrun_runner  reject   (+ the same for host)
-- The runner script also refuses any database but ssmpd_dryrun, and a request cannot reconnect (no \c, no dblink).

-- 2. nothing leaves the server from the copy
do $$ declare s record; begin
  for s in select srvname from pg_foreign_server loop execute format('drop server %I cascade', s.srvname); end loop;  -- dblink / postgres_fdw targets
  if exists (select 1 from pg_extension where extname = 'http') then
    execute 'revoke execute on all functions in schema ' || (select nspname from pg_namespace n join pg_extension e on e.extnamespace = n.oid where extname = 'http') || ' from public, dryrun_runner';
  end if;
  -- pg_net: requests are sent only after COMMIT and the runner always rolls back; also empty the queue of the copy
  if to_regclass('net.http_request_queue') is not null then execute 'truncate net.http_request_queue'; end if;
end $$;

-- 3. no secrets in the copy
do $$ begin
  if to_regclass('vault.secrets') is not null then execute 'delete from vault.secrets'; end if;
end $$;
-- (add here any table of the dashboard that holds API keys / tokens, e.g. «update <settings table> set <key column> = null»)
select 'ssmpd_dryrun ready for dry runs' as done;
