-- Rollback of 20261213100000_rcm_approval_cases.sql (RCM phase 1a).
-- Refuses (and changes nothing) once the feature was used: any approval case, temporary-cash link, refund, bank account, request of the
-- new kinds, or a booking still flagged payer_pending. Posted journal rows are never deleted (the ledger is not edited) — a used feature
-- is closed by cancelling cases / reversing entries, not by this file. Vault secrets are never touched.
-- Otherwise: the five wrappers are dropped and the saved bodies get their names back, the two patched objects get their saved text back,
-- and the new tables / functions / column are dropped.
begin;
set local lock_timeout = '5s';

do $$ declare n bigint; begin
  if to_regclass('clinic_reception.approval_cases') is null then raise exception 'الملف ده مش متطبّق'; end if;
  select (select count(*) from clinic_reception.approval_cases) + (select count(*) from clinic_reception.approval_case_payments)
       + (select count(*) from clinic_reception.approval_case_refunds) + (select count(*) from clinic_finance.patient_bank_accounts)
       + (select count(*) from clinic_reception.requests where kind in ('approval_conversion', 'approval_refund'))
       + (select count(*) from clinic_reception.appointments where payer_pending) into n;
  if n > 0 then raise exception 'الميزة اتستخدمت (% صف) — الرجوع ممنوع؛ الغي الحالات بدل كده', n; end if;
  -- the wrappers must still be ours (nobody wrapped them after us)
  if position('rcm_approval_cases wrapper' in pg_get_functiondef('clinic_reception.payer_contract_check(jsonb,uuid,date)'::regprocedure)) = 0
     or position('rcm_approval_cases wrapper' in pg_get_functiondef('clinic_reception.set_payer(uuid,uuid,jsonb,uuid)'::regprocedure)) = 0
     or position('rcm_approval_cases wrapper' in pg_get_functiondef('clinic_reception.payer_quote(uuid,uuid)'::regprocedure)) = 0
     or position('rcm_approval_cases wrapper' in pg_get_functiondef('public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure)) = 0
     or position('rcm_approval_cases wrapper' in pg_get_functiondef('clinic_reception.review_operation(uuid,jsonb,uuid)'::regprocedure)) = 0 then
    raise exception 'دالة من الأغلفة اتغلّفت تاني بعد الملف ده — ارجع الملف الأحدث الأول'; end if;
end $$;

-- wrappers → saved bodies
drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_approval_cases(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_approval_cases(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;

drop function clinic_reception.review_operation(uuid, jsonb, uuid);
alter function clinic_reception.review_operation_before_approval_cases(uuid, jsonb, uuid) rename to review_operation;
drop function clinic_reception.payer_quote(uuid, uuid);
alter function clinic_reception.payer_quote_before_approval_cases(uuid, uuid) rename to payer_quote;
drop function clinic_reception.set_payer(uuid, uuid, jsonb, uuid);
alter function clinic_reception.set_payer_before_approval_cases(uuid, uuid, jsonb, uuid) rename to set_payer;
drop function clinic_reception.payer_contract_check(jsonb, uuid, date);
alter function clinic_reception.payer_contract_check_before_approval_cases(jsonb, uuid, date) rename to payer_contract_check;

-- patched objects → saved text
do $$ declare d text; begin
  select def into d from clinic_reception.approval_cases_saved_defs where name = 'money_request_kind';
  execute d;
  select def into d from clinic_reception.approval_cases_saved_defs where name = 'requests_kind_check';
  execute 'alter table clinic_reception.requests drop constraint requests_kind_check';
  execute 'alter table clinic_reception.requests add constraint requests_kind_check ' || d;
end $$;
revoke all on function clinic_reception.money_request_kind(text) from public, anon, authenticated;

-- new RPCs / functions
drop function public.clinic_finance_patient_bank_command(text, jsonb);
drop function clinic_finance.patient_bank_masked(clinic_finance.patient_bank_accounts);
drop function clinic_finance.iban_valid(text), clinic_finance.iban_normalize(text), clinic_finance.rcm_iban_hash(text), clinic_finance.rcm_bank_decrypt(bytea),
  clinic_finance.rcm_bank_encrypt(text), clinic_finance.rcm_crypto_schema(), clinic_finance.rcm_bank_key();
drop function public.clinic_finance_approval_cases(uuid, text);
drop function public.clinic_reception_approval(uuid, text, jsonb, uuid);
drop function clinic_reception.approval_pay_refund(uuid, jsonb, uuid), clinic_reception.approval_post_conversion(uuid, uuid),
  clinic_reception.approval_record(uuid, jsonb, uuid), clinic_reception.approval_case_json(uuid, boolean, uuid),
  clinic_reception.approval_case_drop(uuid, uuid, uuid, text), clinic_reception.approval_case_start(uuid, uuid, uuid, text),
  clinic_reception.approval_case_event(uuid, text, text, text, uuid, text, numeric, text, jsonb), clinic_reception.approval_order_performed_on(uuid),
  clinic_reception.approval_case_order(uuid), clinic_reception.rcm_bucket(int), clinic_reception.rcm_truthy(text), clinic_reception.rcm_today(),
  clinic_reception.rcm_ws_visible(uuid), clinic_reception.rcm_ws_branch(uuid), clinic_reception.rcm_finance_reader(), clinic_reception.rcm_confirmer_role(),
  clinic_reception.rcm_role_label(text), clinic_reception.rcm_admin_has_role(uuid, text);

-- tables (all empty — checked above) and the column
drop table clinic_finance.patient_bank_account_log;
drop table clinic_finance.patient_bank_accounts;
drop table clinic_reception.approval_case_events;
drop table clinic_reception.approval_case_refunds;
drop table clinic_reception.approval_case_payments;
drop table clinic_reception.approval_cases;
alter table clinic_reception.appointments drop column payer_pending;
drop table clinic_reception.approval_cases_saved_defs;

notify pgrst, 'reload schema';
commit;
