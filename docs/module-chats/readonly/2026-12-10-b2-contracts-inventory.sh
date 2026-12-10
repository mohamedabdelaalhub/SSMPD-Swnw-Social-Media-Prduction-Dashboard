# READ-ONLY
# Reception chat 2 — plan B2 (contracts per branch): inventory only — tables, sizes, link columns, policies and the functions that read the
# contracting tables (name / security / length / md5; NO source, no table data, no names). One READ ONLY transaction.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin transaction read only;
-- 1. contracting tables (any schema) + row estimate + whether branch_id exists
select '01 table' q, c.oid::regclass::text tbl, c.reltuples::bigint est_rows, c.relrowsecurity rls,
       exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'branch_id' and not a.attisdropped) has_branch
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
 where c.relkind in ('r', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and c.relname ~ '^contract(ing)?_'
 order by 2;
-- 2. their link columns (entity / agreement / contract / partner / workspace / patient)
select '02 link' q, c.oid::regclass::text tbl, a.attname col, format_type(a.atttypid, a.atttypmod) typ
  from pg_class c join pg_namespace n on n.oid = c.relnamespace join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
 where c.relkind in ('r', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and c.relname ~ '^contract(ing)?_'
   and a.attname ~ '(entity_id|agreement_id|contract_id|partner_id|workspace_id|patient_id|branch_id)$'
 order by 2, 3;
-- 3. RLS policies on them
select '03 policy' q, schemaname || '.' || tablename tbl, policyname, permissive, cmd, roles::text
  from pg_policies where tablename ~ '^contract(ing)?_' order by 2, 3;
-- 4. functions that read them
select '04 fn' q, n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' fn,
       case when p.prosecdef then 'definer' else 'invoker' end sec, length(p.prosrc) len, md5(pg_get_functiondef(p.oid)) md5
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname not in ('pg_catalog', 'information_schema') and p.prokind = 'f' and p.prosrc ~ 'contracting_(entities|entity_contracts|agreements)'
 order by 2;
rollback;
SQL
