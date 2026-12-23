-- Rollback of 20261223235000_simple_shifts_cashier_sees_expected.sql: puts back the exact bodies saved before the patch. No count, shift, hand-in or entry changes.
-- The released screen keeps working: without the figure it goes back to the count with one recount. Run it before the rollback of 20261223233000 or of any earlier file it patched.
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.show_expected_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for r in select sig, def from clinic_finance.show_expected_saved_defs loop execute r.def; end loop;
end $$;
drop function clinic_finance.hand_in_doubt(jsonb, numeric, numeric);
drop function clinic_finance.hand_in_expected(uuid);
drop function clinic_finance.platform_share_next(uuid, numeric);
drop function clinic_finance.blind_own(jsonb);
drop function clinic_finance.sees_expected(uuid);
drop table clinic_finance.show_expected_saved_defs;
notify pgrst, 'reload schema';
commit;
