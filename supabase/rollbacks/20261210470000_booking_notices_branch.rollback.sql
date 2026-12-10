-- Rollback of 20261210470000_booking_notices_branch.sql: booking notices for every branch again (exact previous body).
begin;
set local lock_timeout = '5s';
do $$ declare d text; begin
  select def into d from public.booking_notices_branch_saved_defs where name = 'app_toasts_feed';
  if d is null then raise exception 'الملف مش متطبّق'; end if;
  execute d;
end $$;
drop function if exists public.workspace_in_scope(uuid);
drop table public.booking_notices_branch_saved_defs;
commit;
