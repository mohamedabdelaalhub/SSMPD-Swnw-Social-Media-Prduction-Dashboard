-- Rollback of 20261206600000_hr_phone_attendance.sql: the RPC, helpers and the four phone tables are dropped.
-- Punches already recorded from phones stay in clinic_people.device_punches (they are attendance like any other punch).
begin;
set local lock_timeout = '5s';
do $$ begin if to_regprocedure('public.hr_phone_attendance(text,jsonb)') is null then raise exception 'الحضور بالموبايل مش متطبّق'; end if; end $$;
drop function public.hr_phone_attendance(text, jsonb);
drop function clinic_people.client_ip();
drop function clinic_people.geo_distance_m(numeric, numeric, numeric, numeric);
drop table clinic_people.phone_att_log;
drop table clinic_people.phone_att_people;
drop table clinic_people.phone_att_networks;
drop table clinic_people.phone_att_settings;
commit;
