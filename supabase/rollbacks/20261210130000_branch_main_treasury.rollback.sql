-- Rollback for 20261210130000_branch_main_treasury.sql: the 15 functions get back the EXACT bodies they had (saved in
-- clinic_finance.branch_main_saved_defs) — every «main treasury» lookup is company-wide again.
-- ⚠ Run it only while there is ONE main treasury (no Zamzam main yet): with two mains the old bodies break (see the migration header).
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if to_regclass('clinic_finance.branch_main_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  if (select count(*) from clinic_finance.branch_main_saved_defs) <> 15 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  if (select count(*) from clinic_finance.registers where treasury_kind = 'main') > 1 then
    raise exception 'فيه أكتر من خزينة رئيسية — الرجوع هيكسر التسليم والجرد؛ شيل خزينة الفرع التاني الأول'; end if;
  for r in select def from clinic_finance.branch_main_saved_defs order by name loop execute r.def; end loop;
end $$;
drop table clinic_finance.branch_main_saved_defs;
notify pgrst, 'reload schema';
commit;
