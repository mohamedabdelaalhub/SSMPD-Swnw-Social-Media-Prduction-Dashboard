-- Rollback of 20261223233000_simple_shifts_send_with_advance.sql: the exact old body comes back, so «سلّمت الفلوس» is refused again while pre-service cash is in hand.
-- Shifts already closed stay closed, and cash already on a name stays there (20261223220000 handles it). Run this one before the rollback of 20261223220000.
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.send_advance_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for r in select def from clinic_finance.send_advance_saved_defs loop execute r.def; end loop;
end $$;
drop table clinic_finance.send_advance_saved_defs;
notify pgrst, 'reload schema';
commit;
