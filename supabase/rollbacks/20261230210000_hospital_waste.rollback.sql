-- Rollback of 20261230210000_hospital_waste: its two public functions, tables and catalogue rows go; nothing else was changed. It refuses when a real collection was recorded.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from hospital.waste_collections where not is_test) then raise exception 'فيه تجميعات حقيقية: احفظها الأول'; end if; end $$;
drop function public.hospital_waste(uuid, jsonb), public.hospital_waste_act(uuid, text, jsonb), hospital.waste_board(uuid), hospital.waste_room(uuid), hospital.waste_code(text);
drop table hospital.waste_temperatures, hospital.waste_bags, hospital.waste_disposals, hospital.waste_collections;
delete from hospital.numbers where kind = 'waste_bag'; delete from hospital.audit where service = 'waste'; delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'waste'); delete from hospital.notices where service = 'waste';
delete from hospital.files where service = 'waste'; delete from hospital.settings where key like 'waste\_%'; delete from hospital.setting_history where key like 'waste\_%'; delete from hospital.setting_keys where service = 'waste';
delete from hospital.assignments where duty in ('waste_worker', 'waste_supervisor'); delete from hospital.duties where code in ('waste_worker', 'waste_supervisor');
delete from hospital.branch_services where service = 'waste'; delete from hospital.services where code = 'waste';
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
