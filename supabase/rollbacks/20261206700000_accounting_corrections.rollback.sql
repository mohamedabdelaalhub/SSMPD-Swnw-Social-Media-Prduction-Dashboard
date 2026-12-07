-- Rollback of 20261206700000_accounting_corrections («تعديلات الحسابات»).
-- Restores clinic_reception.review_operation and public.clinic_reception_source_fix exactly as they were (the saved functions are
-- renamed back), removes the gates, the report table and the RPC. Postings already made by approved corrections stay: they are normal
-- journal entries (a «doctor_receivable_correction» debt keeps being netted off the doctor's next fee by clinic_reception.post).
-- The reports themselves (clinic_reception.error_reports) are dropped — export them first if they are still needed.
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.review_operation_before_age_gate(uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.source_fix_before_age_gate(uuid,text,jsonb)') is null then
    raise exception '20261206700000 مش متطبّق'; end if;
end $$;

drop function public.clinic_finance_corrections(text, jsonb, uuid);
drop function clinic_reception.error_report_row(clinic_reception.error_reports);
drop function clinic_reception.correction_impact(uuid, text, uuid, jsonb);

drop trigger trg_error_report_sync on clinic_reception.requests;
drop trigger trg_error_report_sync on clinic_reception.source_fixes;
drop function clinic_reception.error_report_sync();

drop function public.clinic_reception_source_fix(uuid, text, jsonb);
alter function clinic_reception.source_fix_before_age_gate(uuid, text, jsonb) set schema public;
alter function public.source_fix_before_age_gate(uuid, text, jsonb) rename to clinic_reception_source_fix;
revoke all on function public.clinic_reception_source_fix(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_source_fix(uuid, text, jsonb) to authenticated;

drop function clinic_reception.review_operation(uuid, jsonb, uuid);
alter function clinic_reception.review_operation_before_age_gate(uuid, jsonb, uuid) rename to review_operation;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;

drop function clinic_reception.correction_doctor_receivable(uuid, uuid, uuid);
drop trigger trg_zz_source_fix_gate on clinic_reception.source_fixes;
drop function clinic_reception.source_fix_gate();
drop trigger trg_zz_correction_gate on clinic_reception.requests;
drop trigger trg_00_correction_role_gate on clinic_reception.requests;
drop function clinic_reception.correction_role_gate();
drop function clinic_reception.correction_gate();
drop function clinic_reception.correction_age_days(text, uuid);
drop function clinic_reception.reception_only();
drop function clinic_reception.correction_staff();

alter table clinic_reception.source_fixes drop column needs_owner, drop column age_days;
drop table clinic_reception.error_reports;

commit;
