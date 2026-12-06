-- Rollback of 20261206213200_report_doctor_dues_balances.sql: «مستحقات الدكاترة» without opening / closing balances again.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.report_doctor_dues_before_balances(date,date,uuid,uuid)') is null then raise exception 'أرصدة أول وآخر الفترة مش متطبّقة'; end if;
end $$;
drop function public.report_doctor_dues(date, date, uuid, uuid);
alter function public.report_doctor_dues_before_balances(date, date, uuid, uuid) rename to report_doctor_dues;
revoke all on function public.report_doctor_dues(date, date, uuid, uuid) from public, anon;
grant execute on function public.report_doctor_dues(date, date, uuid, uuid) to authenticated;
commit;
