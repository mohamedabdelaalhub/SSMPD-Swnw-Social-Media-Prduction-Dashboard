-- Rollback for 20261210700000_finance_branch_scope_h2.sql: tax_month, insurance_month and branch_scope_company get back the EXACT bodies
-- they had (saved in clinic_finance.branch_scope_h2_saved_defs — PR C's versions), then the 4 new helpers are dropped.
-- Run it BEFORE the PR C rollback.
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if to_regclass('clinic_finance.branch_scope_h2_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  if (select count(*) from clinic_finance.branch_scope_h2_saved_defs) <> 3 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for r in select def from clinic_finance.branch_scope_h2_saved_defs order by name loop execute r.def; end loop;
end $$;
drop function clinic_finance.branch_scope_people(jsonb, uuid[]);
drop function clinic_finance.subject_hidden(text, jsonb, jsonb, boolean);
drop function clinic_finance.subject_visible(text, uuid[]);
drop function clinic_finance.person_visible(uuid, uuid[]);
drop table clinic_finance.branch_scope_h2_saved_defs;
notify pgrst, 'reload schema';
commit;
