-- Rollback of 20261207450000_hr_phone_selfie.sql: public.hr_phone_attendance comes back exactly as before (the saved function is
-- renamed back), the selfie policies / helpers / indexes and phone_att_log.selfie_path are dropped. Punches already recorded stay.
-- The private bucket «hr-phone-selfies» is NOT deleted here: this server refuses direct deletes on storage tables
-- (storage.protect_delete). With its policies gone nobody but the service role can read or add photos; the photos keep their
-- <person_id>/<yyyy-mm-dd>/ folders. If the bucket must go, empty / delete it with the Storage API (service role).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_people.hr_phone_attendance_before_selfie(text,jsonb)') is null then raise exception '20261207450000 مش متطبّق'; end if;
end $$;

drop policy if exists hr_phone_selfies_insert on storage.objects;
drop policy if exists hr_phone_selfies_select on storage.objects;

drop function public.hr_phone_attendance(text, jsonb);
alter function clinic_people.hr_phone_attendance_before_selfie(text, jsonb) set schema public;
alter function public.hr_phone_attendance_before_selfie(text, jsonb) rename to hr_phone_attendance;
revoke all on function public.hr_phone_attendance(text, jsonb) from public, anon;
grant execute on function public.hr_phone_attendance(text, jsonb) to authenticated;

drop function public.hr_phone_selfie_allowed(text, boolean);
drop function clinic_people.phone_att_fold(text);
drop index clinic_people.phone_att_log_selfie_once;
drop index clinic_people.phone_att_log_at;
alter table clinic_people.phone_att_log drop column selfie_path;
commit;
