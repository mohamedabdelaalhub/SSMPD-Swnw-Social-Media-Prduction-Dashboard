# READ-ONLY
# RCM phase 1a pre-check (PR claude/rcm-phase1-build-1a) — metadata and counts only, no patient data, no secret values.
# Run by Main Chat through the ops-bridge before the live dry-run of tests/approval-cases-live-rollback.sql.
set -euo pipefail
psql "${DATABASE_URL:?}" -v ON_ERROR_STOP=1 -X -A -t <<'SQL'
begin transaction read only;
select 'pgcrypto_schema', coalesce((select n.nspname from pg_extension e join pg_namespace n on n.oid = e.extnamespace where e.extname = 'pgcrypto'), 'MISSING');
select 'vault_view', to_regclass('vault.decrypted_secrets') is not null;
select 'vault_secret_rcm_patient_bank_key_exists', case when to_regclass('vault.secrets') is null then 'no vault' else
  (select (count(*) > 0)::text from vault.secrets where name = 'rcm_patient_bank_key') end;
select 'already_applied', to_regclass('clinic_reception.approval_cases') is not null;
select 'fn_' || x, to_regprocedure(x) is not null from unnest(array[
  'clinic_reception.payer_contract_check(jsonb,uuid,date)', 'clinic_reception.payer_contract_check_before_consult(jsonb,uuid,date)',
  'clinic_reception.set_payer(uuid,uuid,jsonb,uuid)', 'clinic_reception.payer_quote(uuid,uuid)', 'public.clinic_reception_command(uuid,text,jsonb,uuid)',
  'clinic_reception.review_operation(uuid,jsonb,uuid)', 'clinic_reception.money_request_kind(text)', 'clinic_reception.credit_free(uuid,uuid)',
  'clinic_reception.order_patient_estimate(uuid)', 'clinic_reception.check_money_reference(uuid,text,text,text,uuid)',
  'clinic_reception.doctor_reduction(uuid,numeric,numeric)', 'clinic_reception.cairo_day(timestamptz)', 'public.can_see_branch(uuid)',
  'public.instinct_not_ai()']) x;
select 'requests_kind_check_service_void_once', (select (length(d) - length(replace(d, '''service_void''::text', ''))) / length('''service_void''::text')
  from (select pg_get_constraintdef(oid) d from pg_constraint where conrelid = 'clinic_reception.requests'::regclass and conname = 'requests_kind_check') q);
select 'money_request_kind_visit_edit_once', (select (length(d) - length(replace(d, '''visit_edit''', ''))) / length('''visit_edit''')
  from (select pg_get_functiondef('clinic_reception.money_request_kind(text)'::regprocedure) d) q);
select 'col_' || t || '.' || c, exists (select 1 from information_schema.columns where table_schema = split_part(t, '.', 1) and table_name = split_part(t, '.', 2) and column_name = c)
  from (values ('clinic_reception.workspaces', 'branch_id'), ('clinic_reception.invoices', 'credit_amount'), ('clinic_reception.orders', 'entitlement_id'),
               ('clinic_reception.orders', 'doctor_fee'), ('clinic_reception.journal', 'finance_entry_id'), ('clinic_reception.appointments', 'payer_pending')) v(t, c);
select 'active_insurance_contracts', count(*) from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id
  where c.status = 'active' and e.category = 'insurance';
select 'contract_bookings_total', count(*) from clinic_reception.appointments where payer_kind = 'contract';
select 'approval_photo_objects', count(*) from storage.objects where bucket_id = 'booking-discount-cards';
select 'paid_services_last_12_days_no_claim', count(*) from clinic_reception.invoices i where i.kind = 'service' and i.created_at > now() - interval '12 days'
  and not exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id);
select 'admins_' || r, count(*) from public.admins a, unnest(array['reception', 'accountant', 'financial_manager', 'super_admin', 'customer_service']) r
  where a.active and a.user_id is not null and a.role = r group by r order by r;
select 'accounts_' || code, exists (select 1 from clinic_finance.accounts where code = x.code) from (values ('1112'), ('1121'), ('1122'), ('1194'), ('2120'), ('2150'), ('4153'), ('5111')) x(code);
rollback;
SQL
