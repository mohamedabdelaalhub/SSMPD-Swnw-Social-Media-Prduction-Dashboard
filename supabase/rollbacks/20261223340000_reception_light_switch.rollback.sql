-- Rollback of 20261223340000_reception_light_switch: everyone is on the old screen again (the page treats a missing function as «off»).
begin;
set local lock_timeout = '3s';
drop function public.clinic_reception_light_screen(boolean);
drop table clinic_reception.light_screen_users;
drop table clinic_reception.light_screen_all;
commit;
