-- Rollback of 20261231200000_hospital_operations: its two public functions, its tables, and its rows in the catalogue go. The shared base and the other services stay.
-- It refuses when a branch left setup mode: that data is real.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.branches where not setup_mode) then raise exception 'فيه فرع خرج من وضع التجهيز: احفظ بياناته الأول'; end if;
end $$;
drop function public.hospital_operations(uuid, uuid), public.hospital_operations_act(uuid, text, jsonb);
drop function hospital.operations_board(uuid, uuid), hospital.op_json(uuid, uuid), hospital.op_signs_json(bigint, uuid), hospital.op_sign(uuid, bigint, uuid, text[], text, text, uuid), hospital.operation_account(uuid, uuid), hospital.op_close_missing(uuid),
  hospital.op_open_steps(uuid), hospital.op_clean(hospital.operations), hospital.op_state(hospital.operations), hospital.op_wording(uuid, text), hospital.op_body(text, jsonb), hospital.op_lines(jsonb, integer, text), hospital.op_who(jsonb, text[], text), hospital.op_kit(jsonb);
drop table hospital.op_signs, hospital.op_items, hospital.op_team, hospital.op_counts, hospital.op_stages, hospital.op_waivers, hospital.op_forms, hospital.op_ready, hospital.operations, hospital.op_texts, hospital.op_guide;
drop function hospital.op_guard();
delete from hospital.numbers where kind = 'operation';
delete from hospital.private_views where service = 'operations';
delete from hospital.files where service = 'operations';
delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'operations');
delete from hospital.notices where service = 'operations';
delete from hospital.audit where service = 'operations';
delete from hospital.settings where key in (select key from hospital.setting_keys where service = 'operations');
delete from hospital.setting_history where key in (select key from hospital.setting_keys where service = 'operations');
delete from hospital.setting_keys where service = 'operations';
update hospital.duties set services = array_remove(services, 'operations') where 'operations' = any(services) and cardinality(services) > 1;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['operations']);
delete from hospital.duties where services = array['operations'];
delete from hospital.branch_services where service = 'operations';
delete from hospital.services where code = 'operations';
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
