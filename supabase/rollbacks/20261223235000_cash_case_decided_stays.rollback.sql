-- Rollback of 20261223235000_cash_case_decided_stays.sql: the saved bodies back, the rule and the reopen act dropped.
-- A case reopened in the meantime stays reopened; its earlier decision is in the audit row 'cash_case_reopen' (detail.before).
begin;
set local lock_timeout = '5s';
do $$ declare x record; begin
  if to_regclass('clinic_finance.case_todo_saved_defs') is null then raise exception '20261223235000 مش متطبّق'; end if;
  for x in select def from clinic_finance.case_todo_saved_defs loop execute x.def; end loop;
end $$;
drop function public.clinic_finance_case_reopen(uuid, text);
drop function clinic_finance.case_todo(uuid);
drop function clinic_finance.case_settle_amount(uuid);
drop function clinic_finance.case_settle_left(uuid);
alter function clinic_finance.case_settle_amount_before_left(uuid) rename to case_settle_amount;
drop table clinic_finance.case_todo_saved_defs;
notify pgrst, 'reload schema';
commit;
