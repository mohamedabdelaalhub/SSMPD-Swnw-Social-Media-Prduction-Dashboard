-- Rollback of 20261230330000_lab_rad_quality: six public functions, six tables and two settings go; the devices stay and are not judged any more. The stores were never touched.
-- It refuses when the module is out of the setup mode and readings or faults were recorded.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.lab_rad_outside(uuid)') is not null then raise exception 'ارجع في الأجزاء الأحدث أولًا'; end if;
  if exists (select 1 from lab_rad.settings s where not s.setup_mode and (exists (select 1 from lab_rad.readings r where r.branch_id = s.branch_id) or exists (select 1 from lab_rad.device_events e where e.branch_id = s.branch_id))) then raise exception 'توجد قراءات أو أعطال حقيقية: احفظها أولًا'; end if;
end $$;
drop function public.lab_rad_quality(uuid), public.lab_rad_quality_act(uuid, text, jsonb), public.lab_rad_devices(uuid), public.lab_rad_device_act(uuid, text, jsonb), public.lab_rad_supplies(uuid, text), public.lab_rad_supply_act(uuid, text, jsonb);
drop trigger use_items on lab_rad.samples; drop trigger use_items on lab_rad.repeats; drop trigger use_items on lab_rad.exams;
drop function lab_rad.quality_view(uuid), lab_rad.reading_json(lab_rad.readings), lab_rad.devices_view(uuid), lab_rad.supplies_view(uuid, text), lab_rad.branch_items(uuid), lab_rad.use_trigger(), lab_rad.use_items(uuid, uuid, text, uuid);
create or replace function lab_rad.device_gate(p_device integer) returns text language sql stable security definer set search_path = pg_catalog, public as $$ select null::text $$;
revoke all on function lab_rad.device_gate(integer) from public, anon, authenticated;
drop table lab_rad.item_uses, lab_rad.test_items, lab_rad.stores, lab_rad.device_events, lab_rad.readings, lab_rad.limits;
drop function lab_rad.event_guard();
alter table lab_rad.settings drop column due_alert_days, drop column use_tolerance;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
