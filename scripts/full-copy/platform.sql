-- What Supabase itself provides on live, in the smallest form our SQL needs: roles, auth, storage, realtime, cron, net, vault.
-- Nothing here reaches the outside: cron.schedule only writes a row, net.http_post only writes a row. Run as the superuser supabase_admin.
do $$ declare r record; begin for r in select * from (values
  ('anon', 'nologin noinherit'),
  ('authenticated', 'nologin noinherit'),
  ('service_role', 'nologin noinherit bypassrls'),
  ('authenticator', 'login noinherit'),
  ('supabase_auth_admin', 'nologin noinherit createrole'),
  ('supabase_storage_admin', 'nologin noinherit createrole'),
  ('dashboard_user', 'nologin createdb createrole'),
  ('postgres', 'login createdb createrole replication bypassrls')   -- as on live, postgres is NOT a superuser
) x(name, opt) loop
  if not exists (select 1 from pg_roles where rolname = r.name) then execute format('create role %I ', r.name) || r.opt; end if; end loop; end $$;
grant anon, authenticated, service_role, authenticator, dashboard_user to postgres with admin option;
grant anon, authenticated, service_role to authenticator;
grant pg_monitor, pg_read_all_data, pg_signal_backend to postgres;
alter role anon set statement_timeout = '3s';
alter role authenticated set statement_timeout = '8s';

create schema extensions; grant usage on schema extensions to postgres, anon, authenticated, service_role; grant create on schema extensions to postgres;
create extension pgcrypto schema extensions;
create extension "uuid-ossp" schema extensions;
create extension pg_stat_statements schema extensions;

-- auth ---------------------------------------------------------------------------------------------------------------------
create schema auth authorization supabase_auth_admin;
create table auth.users(id uuid primary key default gen_random_uuid(), instance_id uuid, aud text, role text, email text, encrypted_password text, email_confirmed_at timestamptz, invited_at timestamptz,
  confirmation_token text, recovery_token text, email_change_token_new text, email_change text, last_sign_in_at timestamptz, raw_app_meta_data jsonb, raw_user_meta_data jsonb, is_super_admin boolean, created_at timestamptz, updated_at timestamptz,
  phone text, phone_confirmed_at timestamptz, banned_until timestamptz, deleted_at timestamptz, is_sso_user boolean not null default false, is_anonymous boolean not null default false);
create table auth.identities(id uuid primary key default gen_random_uuid(), provider_id text, user_id uuid references auth.users on delete cascade, identity_data jsonb, provider text, last_sign_in_at timestamptz, created_at timestamptz, updated_at timestamptz);
create table auth.sessions(id uuid primary key default gen_random_uuid(), user_id uuid references auth.users on delete cascade, created_at timestamptz, updated_at timestamptz, not_after timestamptz, user_agent text, ip inet);
create table auth.refresh_tokens(id bigserial primary key, token text, user_id text, revoked boolean, session_id uuid, created_at timestamptz, updated_at timestamptz);
create function auth.uid() returns uuid language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''), nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
create function auth.role() returns text language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role') $$;
create function auth.email() returns text language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'email') $$;
create function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claim', true), ''), nullif(current_setting('request.jwt.claims', true), ''))::jsonb $$;
alter table auth.users owner to supabase_auth_admin; alter table auth.identities owner to supabase_auth_admin; alter table auth.sessions owner to supabase_auth_admin; alter table auth.refresh_tokens owner to supabase_auth_admin;
grant usage on schema auth to postgres, anon, authenticated, service_role;
grant all on all tables in schema auth to postgres with grant option; grant all on all sequences in schema auth to postgres;
grant execute on all functions in schema auth to public;

-- storage ------------------------------------------------------------------------------------------------------------------
create schema storage authorization supabase_storage_admin;
create table storage.buckets(id text primary key, name text not null unique, owner uuid, owner_id text, public boolean default false, avif_autodetection boolean default false, file_size_limit bigint, allowed_mime_types text[], created_at timestamptz default now(), updated_at timestamptz default now());
create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets, name text, owner uuid, owner_id text, metadata jsonb, user_metadata jsonb, version text,
  path_tokens text[] generated always as (string_to_array(name, '/')) stored, created_at timestamptz default now(), updated_at timestamptz default now(), last_accessed_at timestamptz default now(), unique(bucket_id, name));
create function storage.foldername(name text) returns text[] language sql immutable as $$ select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1] $$;
create function storage.filename(name text) returns text language sql immutable as $$ select (string_to_array(name, '/'))[array_length(string_to_array(name, '/'), 1)] $$;
create function storage.extension(name text) returns text language sql immutable as $$ select reverse(split_part(reverse(storage.filename(name)), '.', 1)) $$;
alter table storage.objects enable row level security; alter table storage.buckets enable row level security;
-- on live the owner is supabase_storage_admin and postgres is a member of it: that is how our migrations create policies there
grant supabase_storage_admin to postgres;
alter table storage.objects owner to supabase_storage_admin; alter table storage.buckets owner to supabase_storage_admin;
grant usage on schema storage to postgres, anon, authenticated, service_role; grant all on all tables in schema storage to postgres, anon, authenticated, service_role; grant execute on all functions in schema storage to public;

-- realtime -----------------------------------------------------------------------------------------------------------------
create schema realtime; create schema _realtime;
create table realtime.subscription(id bigint generated always as identity, subscription_id uuid, entity regclass, claims jsonb, created_at timestamp default now());
grant usage on schema realtime to postgres, anon, authenticated, service_role; grant select on realtime.subscription to postgres;
create publication supabase_realtime; alter publication supabase_realtime owner to postgres;

-- cron: only the list of jobs; nothing ever runs by itself -----------------------------------------------------------------
create schema cron;
create table cron.job(jobid bigserial primary key, schedule text not null, command text not null, nodename text default 'localhost', nodeport int default 5432, database text default current_database(), username text default current_user, active boolean not null default true, jobname text unique);
create table cron.job_run_details(jobid bigint, runid bigserial primary key, job_pid int, database text, username text, command text, status text, return_message text, start_time timestamptz, end_time timestamptz);
create function cron.schedule(job_name text, schedule text, command text) returns bigint language sql security definer as $$
  insert into cron.job(jobname, schedule, command, username) values ($1, $2, $3, session_user) on conflict (jobname) do update set schedule = excluded.schedule, command = excluded.command returning jobid $$;
create function cron.schedule(schedule text, command text) returns bigint language sql security definer as $$ insert into cron.job(schedule, command, username) values ($1, $2, session_user) returning jobid $$;
create function cron.unschedule(job_name text) returns boolean language plpgsql security definer as $$ begin delete from cron.job where jobname = $1; if not found then raise exception 'could not find valid entry for job ''%''', $1; end if; return true; end $$;
create function cron.unschedule(job_id bigint) returns boolean language plpgsql security definer as $$ begin delete from cron.job where jobid = $1; if not found then raise exception 'could not find valid entry for job ''%''', $1; end if; return true; end $$;
create function cron.alter_job(job_id bigint, schedule text default null, command text default null, database text default null, username text default null, active boolean default null) returns void language sql security definer as $$
  update cron.job j set schedule = coalesce($2, j.schedule), command = coalesce($3, j.command), database = coalesce($4, j.database), username = coalesce($5, j.username), active = coalesce($6, j.active) where j.jobid = $1 $$;
grant usage on schema cron to postgres; grant all on all tables in schema cron to postgres; grant all on all sequences in schema cron to postgres;

-- net: a request is a row, and it stays a row ------------------------------------------------------------------------------
create schema net;
create table net.http_request_queue(id bigserial, method text not null, url text not null, headers jsonb, body bytea, timeout_milliseconds int);
create table net._http_response(id bigint, status_code int, content_type text, headers jsonb, content text, timed_out bool, error_msg text, created timestamptz not null default now());
create function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{"Content-Type": "application/json"}', timeout_milliseconds int default 5000) returns bigint language sql security definer as $$
  insert into net.http_request_queue(method, url, headers, body, timeout_milliseconds) values ('POST', $1, $4, convert_to($2::text, 'UTF8'), $5) returning id $$;
create function net.http_get(url text, params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds int default 5000) returns bigint language sql security definer as $$
  insert into net.http_request_queue(method, url, headers, timeout_milliseconds) values ('GET', $1, $3, $4) returning id $$;
grant usage on schema net to postgres, anon, authenticated, service_role; grant all on all tables in schema net to postgres; grant all on all sequences in schema net to postgres;

-- vault: no secret is ever put here ----------------------------------------------------------------------------------------
create schema vault;
create table vault.secrets(id uuid primary key default gen_random_uuid(), name text unique, description text not null default '', secret text not null, key_id uuid, nonce bytea, created_at timestamptz not null default now(), updated_at timestamptz not null default now());
create view vault.decrypted_secrets as select id, name, description, secret, secret as decrypted_secret, key_id, nonce, created_at, updated_at from vault.secrets;
create function vault.create_secret(new_secret text, new_name text default null, new_description text default '', new_key_id uuid default null) returns uuid language sql security definer as $$ insert into vault.secrets(secret, name, description) values ($1, $2, coalesce($3, '')) returning id $$;
create function vault.update_secret(secret_id uuid, new_secret text default null, new_name text default null, new_description text default null, new_key_id uuid default null) returns void language sql security definer as $$
  update vault.secrets s set secret = coalesce($2, s.secret), name = coalesce($3, s.name), description = coalesce($4, s.description), updated_at = now() where s.id = $1 $$;
grant usage on schema vault to postgres, service_role; grant select, delete on vault.secrets, vault.decrypted_secrets to postgres, service_role;

-- «create extension if not exists pg_cron / pg_net» in a migration must be a no-op here
insert into pg_extension(oid, extname, extowner, extnamespace, extrelocatable, extversion) values
  (90001, 'pg_cron', 10, 'pg_catalog'::regnamespace, false, '1.6'), (90002, 'pg_net', 10, 'extensions'::regnamespace, false, '0.14'), (90003, 'supabase_vault', 10, 'vault'::regnamespace, false, '0.3');

-- the database is postgres's own; public is open to it as on live
do $$ begin execute format('alter database %I owner to postgres', current_database()); execute format('alter database %I set search_path = "$user", public, extensions', current_database()); end $$;
alter schema public owner to pg_database_owner; grant usage on schema public to anon, authenticated, service_role;
alter default privileges for role postgres in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges for role postgres in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges for role postgres in schema public grant all on functions to anon, authenticated, service_role;
