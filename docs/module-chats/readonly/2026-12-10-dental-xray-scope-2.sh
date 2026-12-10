# READ-ONLY
# Reception chat 2 — «أشعة أسنان» part 2: the remaining function bodies (raw) + small column lists. Codes only, no names, no table data.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin transaction read only;
select '01 col ' || c.relname q, a.attname, format_type(a.atttypid, a.atttypmod) typ, a.attnotnull nn, pg_get_expr(d.adbin, d.adrelid) dflt
  from pg_class c join pg_namespace n on n.oid = c.relnamespace join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
  left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
 where (n.nspname, c.relname) in (('clinic_finance', 'audit'), ('clinic_reception', 'doctor_agreements'), ('clinic_reception', 'provider_service_scopes'))
 order by 1, a.attnum;
-- which functions raise «راجع الخدمة وطبيبها» (names only)
select '02 raises' q, p.oid::regprocedure::text from pg_proc p where p.prosrc like '%راجع الخدمة وطبيبها%' order by 2;
select '===== ' || p.oid::regprocedure::text || ' md5 ' || md5(pg_get_functiondef(p.oid)) || E'\n' || pg_get_functiondef(p.oid)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where (n.nspname = 'clinic_reception' and p.proname in ('provider_serves_code', 'provider_serves', 'scope_from_contract_trg', 'sync_doctor_contract_before_units'))
    or (n.nspname = 'clinic_finance' and p.proname in ('contract_fee_from_payload', 'contract_name_from_hr', 'contract_own_patient_from_payload', 'is_owner_override'))
 order by 1;
rollback;
SQL
