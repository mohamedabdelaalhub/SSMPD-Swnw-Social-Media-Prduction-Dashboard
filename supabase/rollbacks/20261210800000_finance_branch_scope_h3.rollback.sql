-- Rollback for 20261210800000_finance_branch_scope_h3.sql: the wrapper clinic_finance_business_command, clinic_people.finance_business_v1,
-- clinic_finance.stamp_branch, tax_month, insurance_month, branch_scope_company and branch_scope_people get back the EXACT bodies they had
-- (saved in clinic_finance.branch_scope_h3_saved_defs — H2's versions); then the stamp trigger, request_row_hidden and the
-- business_requests.branch_id column are dropped. Run it BEFORE the H2 rollback.
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if to_regclass('clinic_finance.branch_scope_h3_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  if (select count(*) from clinic_finance.branch_scope_h3_saved_defs) <> 7 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for r in select def from clinic_finance.branch_scope_h3_saved_defs order by name loop execute r.def; end loop;
end $$;
drop function clinic_finance.request_row_hidden(text, jsonb, jsonb, jsonb, boolean, jsonb);
drop trigger business_requests_aa_branch_stamp on clinic_finance.business_requests;
drop function clinic_finance.business_request_branch_stamp();
alter table clinic_finance.business_requests drop column branch_id;
drop table clinic_finance.branch_scope_h3_saved_defs;
notify pgrst, 'reload schema';
commit;
