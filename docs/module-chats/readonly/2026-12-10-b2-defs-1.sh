# READ-ONLY
# Reception chat 2 — B2-2: full definitions of the contracts-screen RPCs (the definer ones + their wrapper chains). Function source only,
# no table data. Paste the output VERBATIM (raw pg_get_functiondef, with the CREATE header) — the patches are anchored on it and md5-checked.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -t <<'SQL'
begin transaction read only;
select '===== ' || p.oid::regprocedure::text || ' md5 ' || md5(pg_get_functiondef(p.oid)) || E'\n' || pg_get_functiondef(p.oid)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where (n.nspname = 'public' and p.proname in ('contracting_entities_overview', 'contracting_entities_overview_before_money_scope',
         'contracting_entities_overview_categories', 'contract_entity_financial_rows', 'contract_entity_financial_rows_before_money_scope',
         'contracting_contract_activate', 'delete_contracting_entity', 'contracting_hub_rows', 'contracting_create_settlement',
         'contracting_create_settlement_before_money_scope', 'list_active_contracts_for_registration', 'list_contracts_for_patient_visit'))
    or (n.nspname = 'clinic_reception' and p.proname = 'contract_entity_financial_rows_before_reception')
 order by n.nspname, p.proname, p.oid;
rollback;
SQL
