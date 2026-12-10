-- Rollback for 20261210150000_finance_branch_scope_a.sql: the 8 patched functions get back the EXACT bodies they had (saved in
-- clinic_finance.branch_scope_a_saved_defs), then the 9 helpers are dropped — the finance reads are company-wide again.
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if to_regclass('clinic_finance.branch_scope_a_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  if (select count(*) from clinic_finance.branch_scope_a_saved_defs) <> 8 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for r in select def from clinic_finance.branch_scope_a_saved_defs order by name loop execute r.def; end loop;
end $$;
drop function clinic_finance.branch_scope_json(jsonb);
drop function clinic_finance.branch_rows_outside(uuid[]);
drop function clinic_finance.branch_scope_walk(jsonb, uuid[], jsonb, int);
drop function clinic_finance.json_row_branch(jsonb, jsonb);
drop function clinic_finance.branch_map(jsonb);
drop function clinic_finance.try_uuid(text);
drop function clinic_finance.branch_visible(uuid);
drop function clinic_finance.in_branches(uuid, uuid[]);
drop function clinic_finance.visible_branches();
drop table clinic_finance.branch_scope_a_saved_defs;
notify pgrst, 'reload schema';
commit;
