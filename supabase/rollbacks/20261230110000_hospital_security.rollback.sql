-- Rollback of 20261230110000_hospital_security: its two public functions, its tables, and its rows in the catalogue go. The shared base stays.
-- It refuses when a branch left setup mode: that data is real.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.branches where not setup_mode) then raise exception 'فيه فرع خرج من وضع التجهيز: احفظ بياناته الأول'; end if;
end $$;
drop function public.hospital_security(uuid, date), public.hospital_security_act(uuid, text, jsonb);
drop function hospital.security_board(uuid, date), hospital.entry_no(inpatient.bookings), hospital.stay_bed(uuid), hospital.round_slots(uuid, date, date);
drop table hospital.security_handovers, hospital.incident_notes, hospital.incidents, hospital.material_moves, hospital.office_checks, hospital.round_rooms, hospital.security_rounds, hospital.companions, hospital.patient_permits, hospital.gate_entries;
delete from hospital.private_views where service = 'security';
delete from hospital.files where service = 'security';
delete from hospital.approval_steps where approval_id in (select id from hospital.approvals where service = 'security');
delete from hospital.approvals where service = 'security';
delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'security');
delete from hospital.notices where service = 'security';
delete from hospital.audit where service = 'security';
delete from hospital.settings where key in (select key from hospital.setting_keys where service = 'security');
delete from hospital.setting_history where key in (select key from hospital.setting_keys where service = 'security');
delete from hospital.setting_keys where service = 'security';
update hospital.duties set services = array_remove(services, 'security') where 'security' = any(services) and cardinality(services) > 1;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['security']);
delete from hospital.duties where services = array['security'];
delete from hospital.numbers where kind = 'exit_permit';
delete from hospital.branch_services where service = 'security';
delete from hospital.services where code = 'security';
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
