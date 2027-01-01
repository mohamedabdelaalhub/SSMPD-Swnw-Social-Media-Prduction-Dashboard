-- Rollback of 20261227100000_nursing_smoking: the nurse door goes, doctor_day returns to its previous body. Recorded smoking entries stay in the files,
-- and clinic_reception.smoking_log is kept when it holds rows.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.nursing_smoking(uuid, jsonb);
drop function public.doctor_day(text, jsonb);
alter function clinic_reception.doctor_day_before_smoking(text, jsonb) set schema public;
alter function public.doctor_day_before_smoking(text, jsonb) rename to doctor_day;
revoke all on function public.doctor_day(text, jsonb) from public, anon;
grant execute on function public.doctor_day(text, jsonb) to authenticated;   -- grant-decision: public.doctor_day — same as before
do $$ begin
  if not exists (select 1 from clinic_reception.smoking_log) then drop table clinic_reception.smoking_log; end if;
end $$;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
