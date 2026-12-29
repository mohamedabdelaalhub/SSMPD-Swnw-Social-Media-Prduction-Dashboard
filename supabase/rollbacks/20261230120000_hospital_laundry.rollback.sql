-- Rollback of 20261230120000_hospital_laundry: its two public functions, its tables, and its rows in the catalogue go. The shared base stays.
-- It refuses when a branch left setup mode: that data is real.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.branches where not setup_mode) then raise exception 'فيه فرع خرج من وضع التجهيز: احفظ بياناته الأول'; end if;
end $$;
drop function public.hospital_laundry(uuid, date), public.hospital_laundry_act(uuid, text, jsonb);
drop function hospital.laundry_board(uuid, date), hospital.linen_balance(uuid, text);
drop table hospital.linen_requests, hospital.linen_custody, hospital.linen_deliveries, hospital.linen_receipts, hospital.linen_cycles;
delete from hospital.private_views where service = 'laundry';
delete from hospital.files where service = 'laundry';
delete from hospital.approval_steps where approval_id in (select id from hospital.approvals where service = 'laundry');
delete from hospital.approvals where service = 'laundry';
delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'laundry');
delete from hospital.notices where service = 'laundry';
delete from hospital.audit where service = 'laundry';
delete from hospital.settings where key in (select key from hospital.setting_keys where service = 'laundry');
delete from hospital.setting_history where key in (select key from hospital.setting_keys where service = 'laundry');
delete from hospital.setting_keys where service = 'laundry';
update hospital.duties set services = array_remove(services, 'laundry') where 'laundry' = any(services) and cardinality(services) > 1;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['laundry']);
delete from hospital.duties where services = array['laundry'];
delete from hospital.numbers where kind = 'linen_cycle';
delete from hospital.branch_services where service = 'laundry';
delete from hospital.services where code = 'laundry';
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
