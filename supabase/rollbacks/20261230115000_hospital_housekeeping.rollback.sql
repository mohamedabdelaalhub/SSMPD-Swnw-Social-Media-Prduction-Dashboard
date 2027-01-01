-- Rollback of 20261230115000_hospital_housekeeping: its two public functions, its tables, and its rows in the catalogue go. The shared base stays.
-- It refuses when a branch left setup mode: that data is real.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.branches where not setup_mode) then raise exception 'فيه فرع خرج من وضع التجهيز: احفظ بياناته الأول'; end if;
end $$;
drop function public.hospital_housekeeping(uuid, date), public.hospital_housekeeping_act(uuid, text, jsonb);
drop function hospital.housekeeping_board(uuid, date), hospital.clean_open(uuid, text), hospital.clean_list(uuid), hospital.clean_places(uuid);
drop table hospital.clean_scores, hospital.clean_rounds, hospital.clean_jobs;
delete from hospital.private_views where service = 'housekeeping';
delete from hospital.files where service = 'housekeeping';
delete from hospital.approval_steps where approval_id in (select id from hospital.approvals where service = 'housekeeping');
delete from hospital.approvals where service = 'housekeeping';
delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'housekeeping');
delete from hospital.notices where service = 'housekeeping';
delete from hospital.audit where service = 'housekeeping';
delete from hospital.settings where key in (select key from hospital.setting_keys where service = 'housekeeping');
delete from hospital.setting_history where key in (select key from hospital.setting_keys where service = 'housekeeping');
delete from hospital.setting_keys where service = 'housekeeping';
update hospital.duties set services = array_remove(services, 'housekeeping') where 'housekeeping' = any(services) and cardinality(services) > 1;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['housekeeping']);
delete from hospital.duties where services = array['housekeeping'];
delete from hospital.branch_services where service = 'housekeeping';
delete from hospital.services where code = 'housekeeping';
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
