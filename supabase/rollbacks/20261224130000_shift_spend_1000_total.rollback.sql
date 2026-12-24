-- Exact rollback of 20261224130000_shift_spend_1000_total.sql. Spends already made keep their entries.
begin;
set local lock_timeout = '5s';

do $$ declare r record; begin
  if to_regclass('clinic_finance.spend_total_saved_defs') is null then raise exception 'الملف مش مطبق'; end if;
  for r in select def from clinic_finance.spend_total_saved_defs order by sig loop execute r.def; end loop;
end $$;
alter table clinic_finance.registers alter column shift_expense_allowance set default 500, alter column shift_expense_max set default 300;
drop function clinic_finance.spend_free_left(uuid);
drop function clinic_finance.shift_spent_free(uuid);
drop table clinic_finance.spend_total_saved_defs;
notify pgrst, 'reload schema';
commit;
