-- Rollback of 20261230200000_hospital_cleaning_supplies: its two public functions, tables and catalogue rows go; the shared base stays. The later files (waste, kitchen, produce, summary) are rolled back first: they use its places, rooms and charges.
-- It refuses when a real line (is_test = false) was recorded.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.supply_moves where not is_test) then raise exception 'فيه حركات حقيقية: احفظها الأول'; end if;
  if exists (select 1 from hospital.services where code in ('waste', 'kitchen', 'prices', 'produce', 'summary')) then raise exception 'ارجع عن ملفات الخدمات التالية الأول'; end if;
end $$;
drop function public.hospital_supplies(uuid, jsonb), public.hospital_supplies_act(uuid, text, jsonb), hospital.supplies_board(uuid, jsonb), hospital.supply_item(uuid, text), hospital.supply_left(integer), hospital.issue_place(uuid, text), hospital.issue_places(uuid), hospital.stays_now(uuid), hospital.degrees(text, text);
drop table hospital.charges, hospital.service_stores, hospital.supply_standards, hospital.supply_requests, hospital.supply_moves, hospital.supply_items;
delete from hospital.audit where service = 'supplies'; delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'supplies'); delete from hospital.notices where service = 'supplies';
delete from hospital.files where service = 'supplies'; delete from hospital.settings where key like 'supplies\_%'; delete from hospital.setting_history where key like 'supplies\_%'; delete from hospital.setting_keys where service = 'supplies';
delete from hospital.assignments where duty in ('supplies_keeper', 'supplies_supervisor', 'room_worker', 'hotel_accounts', 'nursing_head'); delete from hospital.duties where code in ('supplies_keeper', 'supplies_supervisor', 'room_worker', 'hotel_accounts', 'nursing_head');
delete from hospital.branch_services where service = 'supplies'; delete from hospital.services where code = 'supplies';
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
