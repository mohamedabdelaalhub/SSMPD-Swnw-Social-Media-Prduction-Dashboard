-- Rollback of 20261230230000_hospital_produce: its two public functions, tables and catalogue rows go; nothing else was changed. It refuses when a real request was recorded.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from hospital.produce_orders where not is_test) then raise exception 'فيه طلبات حقيقية: احفظها الأول'; end if; end $$;
drop function public.hospital_produce(uuid, jsonb), public.hospital_produce_act(uuid, text, jsonb), hospital.produce_board(uuid), hospital.produce_prices(uuid), hospital.expected_meals(uuid);
drop table hospital.produce_lines, hospital.produce_orders, hospital.produce_items;
delete from hospital.numbers where kind = 'produce_order'; delete from hospital.audit where service = 'produce'; delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'produce'); delete from hospital.notices where service = 'produce';
delete from hospital.approval_steps where approval_id in (select id from hospital.approvals where service = 'produce'); delete from hospital.approvals where service = 'produce'; delete from hospital.files where service = 'produce';
delete from hospital.settings where key like 'produce\_%'; delete from hospital.setting_history where key like 'produce\_%'; delete from hospital.setting_keys where service = 'produce';
delete from hospital.assignments where duty like 'produce\_%'; delete from hospital.duties where code like 'produce\_%';
delete from hospital.branch_services where service = 'produce'; delete from hospital.services where code = 'produce';
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
