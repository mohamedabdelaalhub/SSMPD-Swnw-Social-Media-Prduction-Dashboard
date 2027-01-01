-- READ-ONLY pre-flight for 20261218610000_system_supervisor (dry-run or apply): is this a quiet moment?
-- Lists every other session that is inside a transaction or waiting, how old its transaction is, and how many APP tables it holds a lock on.
-- No query text, no parameters, no row data (only the first word of the statement: select / update / …). Changes nothing.
-- Go when the last row says GO: no other transaction older than 5 s holding a lock on an app table, and nobody waiting on a lock.
with app as (
  select c.oid from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where c.relkind in ('r', 'p')
     and n.nspname not in ('pg_catalog', 'information_schema', 'pg_toast', 'auth', 'storage', 'realtime', '_realtime', 'extensions', 'graphql', 'graphql_public',
                           'net', 'cron', 'vault', 'pgsodium', 'pgsodium_masks', 'supabase_functions', 'supabase_migrations', '_analytics', 'pgbouncer', 'pgtle', 'topology')
     and n.nspname !~ '^pg_(temp|toast_temp)'
), s as (
  select a.pid, a.usename, a.application_name, a.state, a.wait_event_type, a.wait_event,
         lower(split_part(ltrim(a.query), ' ', 1)) first_word,
         round(extract(epoch from now() - a.xact_start)::numeric, 1) xact_s,
         round(extract(epoch from now() - a.state_change)::numeric, 1) state_s,
         (select count(distinct l.relation) from pg_locks l where l.pid = a.pid and l.granted and l.relation in (select oid from app)) app_tables_locked,
         (select count(*) from pg_locks l where l.pid = a.pid and not l.granted) waiting_locks
    from pg_stat_activity a
   where a.pid <> pg_backend_pid() and a.backend_type = 'client backend'
     and (a.xact_start is not null or a.wait_event_type = 'Lock')
)
select 'session' kind, pid::text, usename::text, application_name::text, state::text, first_word, xact_s::text xact_age_s, state_s::text state_age_s,
       app_tables_locked::text, waiting_locks::text, coalesce(wait_event_type || '/' || wait_event, '') waiting_on
  from s
union all
select 'verdict', null, null, null, null, null,
       (select max(xact_s) from s)::text,
       null,
       (select count(*) from s where xact_s > 5 and app_tables_locked > 0)::text,
       (select coalesce(sum(waiting_locks), 0) from s)::text,
       case when exists (select 1 from s where xact_s > 5 and app_tables_locked > 0) or exists (select 1 from s where waiting_locks > 0)
            then 'WAIT — long transaction on app tables or a lock wait' else 'GO' end
order by 1 desc, 7 desc nulls last;
