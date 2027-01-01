-- Nightly check (read only): a table rule that applies to signed-in accounts must not use a function they cannot run
-- (every read/write it guards then fails with 42501, whatever the role). Expected: zero rows.
select n.nspname || '.' || c.relname as tbl, p.polname as rule, d.refobjid::regprocedure::text as function
  from pg_depend d
  join pg_policy p on p.oid = d.objid and d.classid = 'pg_policy'::regclass
  join pg_class c on c.oid = p.polrelid
  join pg_namespace n on n.oid = c.relnamespace
 where d.refclassid = 'pg_proc'::regclass
   and (p.polroles = '{0}'::oid[] or 'authenticated'::regrole = any(p.polroles))
   and not has_function_privilege('authenticated', d.refobjid, 'execute')
 order by 1, 2, 3;
