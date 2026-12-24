-- Exact rollback of 20261224250000_late_shortage_fresh_count.sql.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare x record;
begin
  if to_regclass('clinic_finance.late_shortage_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for x in select * from clinic_finance.late_shortage_saved_defs loop execute x.def; end loop;
end $$;
drop function public.clinic_finance_case_count_override(uuid, text);
drop function clinic_finance.case_settle_amount(uuid);
alter function clinic_finance.case_settle_amount_before_count(uuid) rename to case_settle_amount;
drop function clinic_finance.case_count_check(uuid);
drop function clinic_finance.case_last_count(uuid);
drop table clinic_finance.case_count_overrides;   -- the reasons stay in clinic_finance.audit ('cash_case_count_override')
drop table clinic_finance.late_shortage_saved_defs;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
