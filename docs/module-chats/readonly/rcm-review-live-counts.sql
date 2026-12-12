# READ-ONLY
-- psql "${DATABASE_URL:?}" -f docs/module-chats/readonly/rcm-review-live-counts.sql
-- Counts / names only. No patient data, no names, no phones.
select 'cron_jobs' k, count(*)::text v from cron.job;
select jobname from cron.job order by 1;
select 'admins_by_role' k, role, count(*) from public.admins group by role order by 2;
select 'contract_status' k, status, count(*) from public.contracting_entity_contracts group by status order by 2;
select 'insurance_plans' k, count(*) from public.insurance_plans;
select 'insurance_plan_rules' k, count(*) from public.insurance_plan_service_rules;
select 'contract_patient_links_current' k, count(*) from public.contract_patient_links where linked_until is null;
select 'entity_claim_batches_by_status' k, status, count(*) from clinic_finance.entity_claim_batches group by status;
select 'entity_claim_batch_lines' k, count(*) from clinic_finance.entity_claim_batch_lines;
select 'insurance_claims' k, count(*) from clinic_finance.insurance_claims;
select 'reception_claims_by_status' k, status, count(*) from clinic_reception.claims group by status;
select 'claim_followups' k, count(*) from clinic_finance.claim_followups;
select 'entity_billing_terms' k, count(*) from clinic_finance.entity_billing_terms;
select 'price_lists_by_status' k, status, count(*) from clinic_prices.lists group by status;
select 'contracts_with_admin_fee' k, count(*) from public.contracting_entity_contracts where coalesce(admin_fee_percent,0) > 0;
select 'appointments_payer_kind' k, payer_kind, count(*) from clinic_reception.appointments group by payer_kind;
select 'staff_target_incentives' k, status, count(*) from public.staff_target_incentives group by status;
select 'account_1292_1193_exist' k, code from clinic_finance.accounts where code in ('1121','1123','1193','1292','5230','4153','4191');
