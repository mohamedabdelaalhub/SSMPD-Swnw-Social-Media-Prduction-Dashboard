-- Exact rollback of 20261219300000_doctor_dues_opener_shift: drops the wrapper and the 4-argument workday_rx_shift, puts the saved body back
-- as clinic_finance.workday_case(uuid) (same grants: none for public/anon/authenticated). Read-only functions; no data touched.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.workday_case_before_opener(uuid)') is null then raise exception 'الملف 20261219300000 مش متطبّق'; end if;
end $$;
drop function clinic_finance.workday_case(uuid);
alter function clinic_finance.workday_case_before_opener(uuid) rename to workday_case;
revoke all on function clinic_finance.workday_case(uuid) from public, anon, authenticated;
drop function clinic_finance.workday_rx_shift(uuid, timestamptz, uuid, uuid);
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
