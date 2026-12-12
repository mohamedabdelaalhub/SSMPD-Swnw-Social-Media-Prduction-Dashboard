# READ-ONLY
-- RCM Phase 0: exact live shape of the objects that exist live but have no CREATE/ALTER in supabase/migrations.
-- psql "${DATABASE_URL:?}" -f docs/module-chats/readonly/rcm-p0-live-shape.sql
-- Schema metadata only (names/types/defaults/definitions). No table rows are read, no patient data.
\pset pager off
\echo '== 1. columns =='
select table_schema, table_name, ordinal_position, column_name, data_type, udt_name,
       character_maximum_length, numeric_precision, numeric_scale, is_nullable, column_default
from information_schema.columns
where (table_schema, table_name) in (('public','insurance_plans'),('public','insurance_plan_service_rules'),
      ('public','contract_patient_links'),('public','contracting_entities'),('public','contracting_entity_contracts'),
      ('clinic_finance','insurance_claims'),('clinic_finance','insurance_actions'),('clinic_finance','entity_billing_terms'),
      ('clinic_finance','entity_claim_batches'),('clinic_finance','entity_claim_batch_lines'),('public','patient_visits'))
order by 1,2,3;
\echo '== 2. constraints =='
select n.nspname, c.relname, k.conname, k.contype, pg_get_constraintdef(k.oid) as def
from pg_constraint k join pg_class c on c.oid=k.conrelid join pg_namespace n on n.oid=c.relnamespace
where (n.nspname, c.relname) in (('public','insurance_plans'),('public','insurance_plan_service_rules'),
      ('public','contract_patient_links'),('public','contracting_entities'),
      ('clinic_finance','insurance_claims'),('clinic_finance','entity_billing_terms'),
      ('clinic_finance','entity_claim_batches'),('clinic_finance','entity_claim_batch_lines'))
order by 1,2,3;
\echo '== 3. indexes =='
select schemaname, tablename, indexname, indexdef from pg_indexes
where (schemaname, tablename) in (('public','insurance_plans'),('public','insurance_plan_service_rules'),
      ('public','contract_patient_links'),('public','contracting_entities'),
      ('clinic_finance','insurance_claims'),('clinic_finance','entity_billing_terms'),
      ('clinic_finance','entity_claim_batches'),('clinic_finance','entity_claim_batch_lines'))
order by 1,2,3;
\echo '== 4. RLS flags =='
select n.nspname, c.relname, c.relrowsecurity, c.relforcerowsecurity, pg_get_userbyid(c.relowner) as owner
from pg_class c join pg_namespace n on n.oid=c.relnamespace
where (n.nspname, c.relname) in (('public','insurance_plans'),('public','insurance_plan_service_rules'),
      ('public','contract_patient_links'),('public','contracting_entities'),
      ('clinic_finance','insurance_claims'),('clinic_finance','entity_billing_terms'),
      ('clinic_finance','entity_claim_batches'),('clinic_finance','entity_claim_batch_lines'))
order by 1,2;
\echo '== 5. policies =='
select schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check from pg_policies
where (schemaname, tablename) in (('public','insurance_plans'),('public','insurance_plan_service_rules'),
      ('public','contract_patient_links'),('public','contracting_entities'),
      ('clinic_finance','insurance_claims'),('clinic_finance','entity_billing_terms'),
      ('clinic_finance','entity_claim_batches'),('clinic_finance','entity_claim_batch_lines'))
order by 1,2,3;
\echo '== 6. table grants =='
select table_schema, table_name, grantee, privilege_type from information_schema.role_table_grants
where (table_schema, table_name) in (('public','insurance_plans'),('public','insurance_plan_service_rules'),
      ('public','contract_patient_links'),('public','contracting_entities'),
      ('clinic_finance','insurance_claims'),('clinic_finance','entity_billing_terms'))
  and grantee in ('anon','authenticated','service_role','public')
order by 1,2,3,4;
\echo '== 7. triggers =='
select n.nspname, c.relname, t.tgname, pg_get_triggerdef(t.oid) as def
from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace
where not t.tgisinternal and (n.nspname, c.relname) in (('public','insurance_plans'),('public','insurance_plan_service_rules'),
      ('public','contract_patient_links'),('public','contracting_entities'),
      ('clinic_finance','insurance_claims'),('clinic_finance','entity_billing_terms'))
order by 1,2,3;
\echo '== 8. account codes used by reception/finance claims (code, active flag columns only) =='
select column_name from information_schema.columns where table_schema='clinic_finance' and table_name='accounts' order by ordinal_position;
\echo '== 9. row counts only =='
select 'insurance_plans' t, count(*) from public.insurance_plans
union all select 'insurance_plan_service_rules', count(*) from public.insurance_plan_service_rules
union all select 'contract_patient_links', count(*) from public.contract_patient_links
union all select 'contracting_entities_with_receivable_code', count(*) from public.contracting_entities where receivable_account_code is not null;
