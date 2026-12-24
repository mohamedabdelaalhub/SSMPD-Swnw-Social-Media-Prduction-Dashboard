-- Exact rollback of 20261224130000_shift_spend_1000_total.sql. Spends already made keep their entries; a limit somebody changed since stays as he set it.
begin;
set local lock_timeout = '5s';

do $$ declare r record; begin
  if to_regclass('clinic_finance.spend_total_saved_defs') is null then raise exception 'الملف مش مطبق'; end if;
  for r in select def from clinic_finance.spend_total_saved_defs order by sig loop execute r.def; end loop;
end $$;
update clinic_finance.registers r set shift_expense_allowance = s.allowance, shift_expense_max = s.max_one from clinic_finance.spend_total_saved_limits s
 where s.kind = 'register' and s.id = r.id and r.shift_expense_allowance = greatest(s.allowance, 1000) and r.shift_expense_max = greatest(s.max_one, 1000);
update clinic_finance.drawer_floats f set per_spend_max = s.max_one from clinic_finance.spend_total_saved_limits s where s.kind = 'float' and s.id = f.id and f.per_spend_max = 1000;
alter table clinic_finance.registers alter column shift_expense_allowance set default 500, alter column shift_expense_max set default 300;
drop function clinic_finance.spend_free_left(uuid);
drop function clinic_finance.shift_spent_free(uuid);
drop table clinic_finance.spend_total_saved_limits;
drop table clinic_finance.spend_total_saved_defs;
notify pgrst, 'reload schema';
commit;
