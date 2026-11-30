-- «اقفل الموافقات على المالي» (owner 2026-11-29, via main chat 7). The live dry-run of 20261129230000 showed that a RECEPTION user with
-- the workspace 'review' capability (or the reception workspace manager) passes clinic_reception.access(ws,'review') and could approve
-- money requests. From now on, approving OR rejecting any reception request that moves money or touches a receipt / invoice / claim
-- needs clinic_finance.allowed('review') = super_admin / general_manager / financial_manager (with the accounting update permission).
-- The workspace 'review' capability or being the reception manager alone is no longer enough. Message: «القرار ده للمدير المالي أو الإدارة بس».
--
-- Kinds (clinic_reception.requests.kind) — finance only:
--   refund · service_void · method_fix · credit_note · package_cancel · receipt_amount_fix (already, 20261129230000)
--   doctor_payout · supplier_payout · expense · fund
--   claim_correction · claim_submit · claim_contractual · claim_loss · claim_payment
-- Unchanged (stock, not money/receipt/invoice): waste · transfer_loss — they keep the existing review rule.
-- Maker ≠ checker and every kind's own checks stay exactly as they are (this only adds a gate in front).
-- Rename-wrap of clinic_reception.review_operation (saved as review_operation_before_finance_only).
-- Rollback: supabase/rollbacks/20261129240000_finance_only_money_approvals.rollback.sql
begin;

do $$ begin
  if to_regprocedure('clinic_reception.review_operation(uuid,jsonb,uuid)') is null or to_regprocedure('clinic_finance.allowed(text)') is null then
    raise exception 'review_operation / clinic_finance.allowed غير موجودة'; end if;
  if to_regprocedure('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create or replace function clinic_reception.money_request_kind(p_kind text) returns boolean language sql immutable set search_path = pg_catalog as $$
  select p_kind in ('refund', 'service_void', 'method_fix', 'credit_note', 'package_cancel', 'receipt_amount_fix',
                    'doctor_payout', 'supplier_payout', 'expense', 'fund',
                    'claim_correction', 'claim_submit', 'claim_contractual', 'claim_loss', 'claim_payment')
$$;
revoke all on function clinic_reception.money_request_kind(text) from public, anon, authenticated;

alter function clinic_reception.review_operation(uuid, jsonb, uuid) rename to review_operation_before_finance_only;
revoke all on function clinic_reception.review_operation_before_finance_only(uuid, jsonb, uuid) from public, anon, authenticated;

create function clinic_reception.review_operation(p_workspace uuid, p_payload jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_kind text;
begin
  select kind into v_kind from clinic_reception.requests where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace;
  if clinic_reception.money_request_kind(v_kind) and not clinic_finance.allowed('review') then
    raise exception 'القرار ده للمدير المالي أو الإدارة بس' using errcode = '42501';
  end if;
  return clinic_reception.review_operation_before_finance_only(p_workspace, p_payload, p_me);
end $$;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';
commit;
