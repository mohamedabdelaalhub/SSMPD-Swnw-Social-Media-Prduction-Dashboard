-- Rollback of 20261223280000_service_settings_follow_code. New versions stop taking the settings of the old one. Settings already copied stay: they are real settings.
begin;
set local lock_timeout = '3s';
drop trigger services_settings_carry_rows on clinic_reception.services;
drop trigger services_settings_carry_flags on clinic_reception.services;
drop function clinic_reception.service_settings_carry_rows();
drop function clinic_reception.service_settings_carry_flags();
drop function clinic_reception.previous_service_version(uuid, uuid, uuid, text);
commit;
