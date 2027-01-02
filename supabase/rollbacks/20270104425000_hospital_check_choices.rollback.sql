-- Rollback of 20270104425000_hospital_check_choices. Last: the files that read the choices are rolled back before it. A choice made meanwhile is lost with its setting.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
alter table case_file.branches drop column receipt_second, drop column day_case_stay;
alter table lab_rad.settings drop column range_note_on;
delete from hospital.setting_history where key in ('kitchen_allergy_doctor', 'op_both_reason');
delete from hospital.settings where key in ('kitchen_allergy_doctor', 'op_both_reason');
delete from hospital.setting_keys where key in ('kitchen_allergy_doctor', 'op_both_reason');
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
