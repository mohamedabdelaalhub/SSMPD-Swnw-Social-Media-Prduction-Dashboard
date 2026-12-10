-- Rollback for 20261210110000_branch_report_source.sql: public.report_gl and clinic_finance.dept_net_month(date) get back the EXACT bodies
-- they had (saved in clinic_finance.branch_report_saved_defs); the two-argument dept_net_month is dropped.
begin;
set local lock_timeout = '5s';
do $$
declare d text;
begin
  if to_regclass('clinic_finance.branch_report_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  select def into strict d from clinic_finance.branch_report_saved_defs where name = 'report_gl'; execute d;
  drop function if exists clinic_finance.dept_net_month(date, uuid);
  select def into strict d from clinic_finance.branch_report_saved_defs where name = 'dept_net_month'; execute d;
  revoke all on function clinic_finance.dept_net_month(date) from public, anon, authenticated;
end $$;
drop table clinic_finance.branch_report_saved_defs;
notify pgrst, 'reload schema';
commit;
