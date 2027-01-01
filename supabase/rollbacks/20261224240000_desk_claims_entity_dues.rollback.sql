-- Exact rollback of 20261224240000_desk_claims_entity_dues (the audit lines stay). Refused once finance worked on a linked claim (receipt, request, follow-up or batch),
-- because that work has no place on the desk side.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$
declare z record;
begin
  if to_regclass('clinic_finance.desk_claims_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.insurance_claims k where k.desk_claim_id is not null and (
       exists (select 1 from clinic_finance.insurance_claim_receipts r where r.claim_id = k.id) or exists (select 1 from clinic_finance.insurance_actions a where a.claim_id = k.id)
       or exists (select 1 from clinic_finance.claim_followups f where f.claim_id = k.id) or exists (select 1 from clinic_finance.entity_claim_batch_lines l where l.claim_id = k.id))) then
    raise exception 'الرجوع ممنوع: الحسابات اشتغلت على مطالبات جاية من الاستقبال'; end if;
  if position('desk claims wrapper' in pg_get_functiondef('public.entity_claims_workspace(uuid,date,date,text)'::regprocedure)) = 0 then
    raise exception 'فيه ملف أحدث فوق قايمة مطالبات الجهات — ارجع عنه الأول'; end if;
  for z in select * from clinic_finance.desk_claims_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', z.sig; end if;
    execute z.def;
  end loop;
end $$;
drop function public.entity_claims_workspace(uuid, date, date, text);
alter function clinic_finance.entity_claims_workspace_before_desk(uuid, date, date, text) rename to entity_claims_workspace;
alter function clinic_finance.entity_claims_workspace(uuid, date, date, text) set schema public;
revoke all on function public.entity_claims_workspace(uuid, date, date, text) from public, anon, authenticated;
grant execute on function public.entity_claims_workspace(uuid, date, date, text) to authenticated;
drop trigger zz_desk_claim_link on clinic_reception.claims;
drop trigger zz_desk_claim_void on clinic_reception.claims;
drop trigger zz_desk_claim_receipt on clinic_finance.insurance_claim_receipts;
drop trigger zz_desk_claim_action on clinic_finance.insurance_actions;
drop trigger zz_desk_claim_batch on clinic_finance.entity_claim_batches;
drop trigger trg_claim_request_new on clinic_reception.requests;
drop trigger trg_claim_request_approve on clinic_reception.requests;
drop function clinic_reception.claim_request_guard();
drop function clinic_finance.desk_claim_batch();
drop function clinic_finance.desk_claim_action();
drop function clinic_finance.desk_claim_receipt();
drop function clinic_finance.desk_claim_money(uuid, numeric, numeric, text);
drop function clinic_finance.desk_claim_free(uuid);
drop function clinic_finance.desk_claim_follow();
drop function clinic_finance.desk_claims_sync();
drop function clinic_finance.desk_claim_link(uuid);
drop function clinic_finance.desk_claim_doc(uuid);
drop function clinic_reception.visit_performed_at_desk(uuid);
drop function clinic_finance.desk_claim_branch(uuid);
update clinic_reception.claims set snapshot = snapshot - 'finance_claim_id' where snapshot ? 'finance_claim_id';
delete from clinic_finance.insurance_claims where desk_claim_id is not null;
alter table clinic_finance.entity_claim_batch_lines alter column invoice_id set not null;
alter table clinic_finance.insurance_claims drop constraint insurance_claims_one_source;
alter table clinic_finance.insurance_claims alter column invoice_id set not null;
drop index clinic_finance.insurance_claims_desk_claim;
alter table clinic_finance.insurance_claims drop column desk_claim_id;
drop table clinic_finance.desk_claims_saved_defs;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
