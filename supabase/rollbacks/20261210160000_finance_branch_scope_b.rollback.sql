-- Rollback for 20261210160000_finance_branch_scope_b.sql: the 7 patched functions get back the EXACT bodies they had (saved in
-- clinic_finance.branch_scope_b_saved_defs). Run it BEFORE the PR A rollback (it uses PR A's helpers until then).
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if to_regclass('clinic_finance.branch_scope_b_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  if (select count(*) from clinic_finance.branch_scope_b_saved_defs) <> 7 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for r in select def from clinic_finance.branch_scope_b_saved_defs order by name loop execute r.def; end loop;
end $$;
drop table clinic_finance.branch_scope_b_saved_defs;
notify pgrst, 'reload schema';
commit;
