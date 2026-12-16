-- Exact rollback of 20261213930000_intermediate_open_shift_expense: the saved public.clinic_finance_shift_expense body.
-- Expenses already posted on an intermediate shift stay as they are (they were within the shift's proven cash and go through post-review).
begin;
set local lock_timeout = '5s';
do $$
declare d text;
begin
  if to_regclass('clinic_finance.open_expense_saved_defs') is null then raise exception 'الملف 20261213930000 مش متطبّق'; end if;
  select def into d from clinic_finance.open_expense_saved_defs where sig = 'public.clinic_finance_shift_expense(text,jsonb)';
  if d is null then raise exception 'النسخة المحفوظة مش موجودة'; end if;
  execute d;
end $$;
drop table clinic_finance.open_expense_saved_defs;
notify pgrst, 'reload schema';
commit;
