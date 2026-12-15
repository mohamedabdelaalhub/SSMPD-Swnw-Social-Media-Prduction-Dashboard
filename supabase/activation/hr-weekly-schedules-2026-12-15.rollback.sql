-- Rollback of hr-weekly-schedules-2026-12-15.sql, from its clinic_people.audit row 'shift_schedule_bulk' (the latest one with source
-- 'owner 2026-12-15 weekly sheets'): deletes the inserted rows, gives every closed row its old valid_to back, re-inserts the replaced
-- future rows with their original ids, and deletes the templates it created when nothing uses them any more. ONE transaction.
begin;
set local lock_timeout = '5s';
do $r$
declare au record; x jsonb;
begin
  select * into au from clinic_people.audit where action = 'shift_schedule_bulk' and after_data->>'source' = 'owner 2026-12-15 weekly sheets' order by id desc limit 1;
  if au is null then raise exception 'the schedule change audit row is not there — nothing to roll back'; end if;
  if exists (select 1 from clinic_people.audit where action = 'shift_schedule_bulk_rollback' and (after_data->>'rollback_of')::bigint = au.id) then
    raise exception 'already rolled back'; end if;
  delete from clinic_people.person_shifts where id in (select (v #>> '{}')::bigint from jsonb_array_elements(au.after_data->'inserted') v);
  for x in select value from jsonb_array_elements(au.before_data->'closed') loop
    update clinic_people.person_shifts set valid_to = nullif(x->>'valid_to', '')::date where id = (x->>'id')::bigint;
  end loop;
  for x in select value from jsonb_array_elements(au.before_data->'replaced') loop
    insert into clinic_people.person_shifts(id, person_id, dow, template_id, valid_from, valid_to, created_by, created_at) overriding system value
    values ((x->>'id')::bigint, (x->>'person_id')::uuid, (x->>'dow')::smallint, nullif(x->>'template_id', '')::uuid, (x->>'valid_from')::date,
            nullif(x->>'valid_to', '')::date, nullif(x->>'created_by', '')::uuid, (x->>'created_at')::timestamptz);
  end loop;
  delete from clinic_people.shift_templates t where t.id in (select (v #>> '{}')::uuid from jsonb_array_elements(au.after_data->'templates_created') v)
    and not exists (select 1 from clinic_people.person_shifts s where s.template_id = t.id);
  insert into clinic_people.audit(actor_id, action, record_id, after_data) values (au.actor_id, 'shift_schedule_bulk_rollback', au.record_id, jsonb_build_object('rollback_of', au.id));
end $r$;
commit;
