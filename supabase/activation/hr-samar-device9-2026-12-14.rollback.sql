-- Rollback of hr-samar-device9-2026-12-14.sql: removes the map 9 → Samar (only if it is still the one this script made) and puts the
-- ignore row back exactly as it was (created_by / created_at from the audit row's before_data). Adds one audit row. ONE transaction.
begin;
set local lock_timeout = '5s';
do $r$
declare au record; pid uuid; b jsonb;
begin
  perform pg_advisory_xact_lock(712251112);
  select * into au from clinic_people.audit where action = 'presence_map' and after_data->>'source' like 'owner 2026-12-14%'
    and after_data->>'device_id' = 'k14pro-205' and (after_data->>'device_user_id')::int = 9 order by id desc limit 1;
  if au is null then raise exception 'the link audit row is not there — nothing to roll back'; end if;
  pid := au.record_id; b := au.before_data->'device_user_ignore';
  delete from clinic_people.device_user_map where device_id = 'k14pro-205' and device_user_id = 9 and person_id = pid;
  if not found then raise exception 'map 9 → Samar is not there any more (changed after the link) — check by hand'; end if;
  if b is not null then
    insert into clinic_people.device_user_ignore(device_id, device_user_id, created_by, created_at)
    values (b->>'device_id', (b->>'device_user_id')::int, nullif(b->>'created_by', '')::uuid, (b->>'created_at')::timestamptz) on conflict do nothing;
  end if;
  insert into clinic_people.audit(actor_id, action, record_id, after_data)
  values (au.actor_id, 'presence_unmap', pid, jsonb_build_object('device_id', 'k14pro-205', 'device_user_id', 9, 'rollback_of', au.id));
end $r$;
commit;
