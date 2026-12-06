-- Rollback of 20261206213000_report_attendance_from_punches.sql: the attendance report reads clinic_people.attendance again.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.report_attendance_summary_before_punches(date,date,uuid)') is null then raise exception 'تقرير الحضور من البصمة مش متطبّق'; end if;
end $$;
drop function public.report_attendance_summary(date, date, uuid);
alter function public.report_attendance_summary_before_punches(date, date, uuid) rename to report_attendance_summary;
revoke all on function public.report_attendance_summary(date, date, uuid) from public, anon;
grant execute on function public.report_attendance_summary(date, date, uuid) to authenticated;
commit;
