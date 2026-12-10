-- Rollback of 20261210420000_booking_registers_branch.sql: the booking snapshot lists every register again (exact previous body).
begin;
set local lock_timeout = '5s';
do $$ declare d text; begin
  select def into d from public.booking_registers_branch_saved_defs where name = 'treasury_booking_snapshot_base';
  if d is null then raise exception 'الملف مش متطبّق'; end if;
  execute d;
end $$;
drop table public.booking_registers_branch_saved_defs;
commit;
