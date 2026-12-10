-- Rollback for 20261210430000_finance_branch_scope_c.sql: the 7 patched functions get back the EXACT bodies they had (saved in
-- clinic_finance.branch_scope_c_saved_defs — the snapshot gets back its PR A body), then the 4 helpers are dropped.
-- Run it BEFORE the PR B and PR A rollbacks.
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if to_regclass('clinic_finance.branch_scope_c_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  if (select count(*) from clinic_finance.branch_scope_c_saved_defs) <> 7 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for r in select def from clinic_finance.branch_scope_c_saved_defs order by name loop execute r.def; end loop;
end $$;
drop function clinic_finance.branch_scope_company(jsonb);
drop function clinic_finance.branch_blank(jsonb);
drop function clinic_finance.branch_scope_claims(jsonb, uuid[]);
drop function clinic_finance.sees_default_branch();
drop table clinic_finance.branch_scope_c_saved_defs;
notify pgrst, 'reload schema';
commit;
