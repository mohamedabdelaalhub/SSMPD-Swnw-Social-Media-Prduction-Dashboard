-- Rollback of 20261230220000_hospital_kitchen: its four public functions, tables and catalogue rows go; nothing else was changed. It refuses when a real order or meal was recorded.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.hotel_orders where not is_test) or exists (select 1 from hospital.meal_sheets where not is_test) then raise exception 'فيه طلبات أو وجبات حقيقية: احفظها الأول'; end if;
  if exists (select 1 from hospital.services where code = 'produce') then raise exception 'ارجع عن ملف توريد الخضار الأول'; end if;
end $$;
drop function public.hospital_prices(uuid, jsonb), public.hospital_prices_act(uuid, text, jsonb), public.hospital_kitchen(uuid, jsonb), public.hospital_kitchen_act(uuid, text, jsonb), hospital.kitchen_board(uuid), hospital.prices_board(uuid), hospital.order_charge(hospital.hotel_orders, uuid),
  hospital.order_conflict(uuid, integer), hospital.meal_late(uuid, date, text, text), hospital.meal_at(uuid, date, text), hospital.diet_now(uuid), hospital.hotel_cost(integer), hospital.hotel_list(uuid, date);
drop table hospital.kitchen_waste, hospital.food_samples, hospital.fridge_readings, hospital.hotel_orders, hospital.meal_lines, hospital.meal_sheets, hospital.kitchen_rooms, hospital.diet_orders, hospital.hotel_prices, hospital.hotel_lists, hospital.hotel_items;
drop function hospital.hotel_price_guard();
delete from hospital.charges where service = 'kitchen'; delete from hospital.numbers where kind = 'food_sample'; delete from hospital.service_stores where service = 'prices';
delete from hospital.audit where service in ('kitchen', 'prices'); delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service in ('kitchen', 'prices')); delete from hospital.notices where service in ('kitchen', 'prices');
delete from hospital.approval_steps where approval_id in (select id from hospital.approvals where service = 'prices'); delete from hospital.approvals where service = 'prices';
delete from hospital.settings where key like 'kitchen\_%'; delete from hospital.setting_history where key like 'kitchen\_%'; delete from hospital.setting_keys where service = 'kitchen';
delete from hospital.assignments where duty in ('kitchen_staff', 'duty_doctor', 'diet_consultant', 'secretary', 'price_approver'); delete from hospital.duties where code in ('kitchen_staff', 'duty_doctor', 'diet_consultant', 'secretary', 'price_approver');
update hospital.duties set services = array_remove(array_remove(services, 'kitchen'), 'prices') where code = 'hotel_accounts';
delete from hospital.branch_services where service in ('kitchen', 'prices'); delete from hospital.services where code in ('kitchen', 'prices');
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
