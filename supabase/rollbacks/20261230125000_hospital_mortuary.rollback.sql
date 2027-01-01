-- Rollback of 20261230125000_hospital_mortuary: its three public functions, its tables, and its rows in the catalogue go. The shared base stays.
-- It refuses when a branch left setup mode: that data is real.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.branches where not setup_mode) then raise exception 'فيه فرع خرج من وضع التجهيز: احفظ بياناته الأول'; end if;
end $$;
drop function public.hospital_mortuary(uuid, date), public.hospital_mortuary_identity(uuid, uuid, text, text), public.hospital_mortuary_act(uuid, text, jsonb);
drop function hospital.mortuary_board(uuid, date);
drop table hospital.mortuary_releases, hospital.mortuary_washing, hospital.mortuary_cases;
delete from hospital.private_views where service = 'mortuary';
delete from hospital.files where service = 'mortuary';
delete from hospital.approval_steps where approval_id in (select id from hospital.approvals where service = 'mortuary');
delete from hospital.approvals where service = 'mortuary';
delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'mortuary');
delete from hospital.notices where service = 'mortuary';
delete from hospital.audit where service = 'mortuary';
delete from hospital.settings where key in (select key from hospital.setting_keys where service = 'mortuary');
delete from hospital.setting_history where key in (select key from hospital.setting_keys where service = 'mortuary');
delete from hospital.setting_keys where service = 'mortuary';
update hospital.duties set services = array_remove(services, 'mortuary') where 'mortuary' = any(services) and cardinality(services) > 1;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['mortuary']);
delete from hospital.duties where services = array['mortuary'];
delete from hospital.numbers where kind = 'mortuary';
delete from hospital.branch_services where service = 'mortuary';
delete from hospital.services where code = 'mortuary';
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
