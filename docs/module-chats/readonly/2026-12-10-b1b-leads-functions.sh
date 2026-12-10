# READ-ONLY
# Reception chat 2 — plan B1b (leads per branch, rest of the server): every function that reads public.leads / lead_* tables, with its security
# mode, whether it is already branch-scoped, md5 and FULL definition (function source only — no table data). One READ ONLY transaction.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin transaction read only;
select '01 list' q, n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' fn,
       case when p.prosecdef then 'definer' else 'invoker' end sec,
       (p.prosrc ~ '(lead_in_scope|branch_read_ids)') scoped, length(p.prosrc) len, md5(pg_get_functiondef(p.oid)) md5
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname not in ('pg_catalog', 'information_schema') and p.prokind = 'f'
   and p.prosrc ~* '\m(public\.)?(leads|lead_attempts|lead_status_log|lead_feedback_tags)\M'
 order by 2;
select '02 def' q, n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' fn, pg_get_functiondef(p.oid) def
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname not in ('pg_catalog', 'information_schema') and p.prokind = 'f' and p.prosecdef
   and p.prosrc ~* '\m(public\.)?(leads|lead_attempts|lead_status_log|lead_feedback_tags)\M'
   and p.prosrc !~ '(lead_in_scope|branch_read_ids)'
 order by 2;
rollback;
SQL
