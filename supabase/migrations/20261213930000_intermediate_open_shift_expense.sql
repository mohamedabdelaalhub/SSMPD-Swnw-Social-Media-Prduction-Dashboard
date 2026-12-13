-- «مصروف وردية» OPEN on an INTERMEDIATE register (owner 2026-12-13, typed, relayed by main chat 9: «وردية مريم مفتوحة»).
-- Today public.clinic_finance_shift_expense('spend') applies the register's per-spend max (shift_expense_max) and per-shift allowance
-- (shift_expense_allowance) on every shift — including Mariam's intermediate register, which shares them with the collection drawers.
-- Change, ONLY when the shift's register is an active intermediate register (clinic_finance.intermediate_register_of):
--   * no per-spend max, no per-shift allowance, and no «مش مفعّلة» refusal when both are 0;
--   * still bounded by the shift's proven cash (the function's own shift_cash check + clinic_finance.post / cash_limit), still the
--     cashier's OWN open shift, the same item list, receipt rules, and the mandatory finance post-review (never the spender);
--   * 'status' carries open_limits (true/false) so the screen shows «مفتوح — في حدود نقدية الوردية».
-- Collection drawers keep their limits exactly as set (2000 / 1000 live). Nothing removed.
-- In-place anchored patches on public.clinic_finance_shift_expense(text,jsonb), old body saved for the exact rollback.
-- Rollback: supabase/rollbacks/20261213930000_intermediate_open_shift_expense.rollback.sql
-- Live dry-run: tests/intermediate-open-shift-expense-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_finance_shift_expense(text,jsonb)') is null or to_regprocedure('clinic_finance.intermediate_register_of(uuid)') is null then
    raise exception 'طبّق مصروفات الوردية (20261120230000) والخزينة الوسيطة (20261206620000) الأول'; end if;
  if to_regclass('clinic_finance.open_expense_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.open_expense_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.open_expense_saved_defs enable row level security;
revoke all on clinic_finance.open_expense_saved_defs from public, anon, authenticated;

do $$
declare d text; p text; i int; n int;
  pairs text[][] := array[
    array[$a$'allowance', sh.a, 'max', sh.m,$a$,
          $b$'allowance', sh.a, 'max', sh.m, 'open_limits', clinic_finance.intermediate_register_of(sh.id) is not null,$b$],
    array[$a$if sh.a <= 0 or sh.m <= 0 then raise exception$a$,
          $b$if clinic_finance.intermediate_register_of(sh.id) is null and (sh.a <= 0 or sh.m <= 0) then raise exception$b$],
    array[$a$if amt > sh.m then raise exception$a$,
          $b$if amt > sh.m and clinic_finance.intermediate_register_of(sh.id) is null then raise exception$b$],
    array[$a$if amt > left_ then raise exception$a$,
          $b$if amt > left_ and clinic_finance.intermediate_register_of(sh.id) is null then raise exception$b$],
    array[$a$return jsonb_build_object('id', v, 'amount', amt, 'left', left_ - amt);$a$,
          $b$return jsonb_build_object('id', v, 'amount', amt, 'left', case when clinic_finance.intermediate_register_of(sh.id) is null then left_ - amt end);$b$]];
begin
  d := pg_get_functiondef('public.clinic_finance_shift_expense(text,jsonb)'::regprocedure);
  insert into clinic_finance.open_expense_saved_defs values ('public.clinic_finance_shift_expense(text,jsonb)', d);
  p := d;
  for i in 1 .. array_length(pairs, 1) loop
    n := (length(p) - length(replace(p, pairs[i][1], ''))) / length(pairs[i][1]);
    if n <> 1 then raise exception 'clinic_finance_shift_expense anchor % found % times (expected 1, md5 %)', i, n, md5(d); end if;
    p := replace(p, pairs[i][1], pairs[i][2]);
  end loop;
  execute p;
end $$;

notify pgrst, 'reload schema';
commit;
