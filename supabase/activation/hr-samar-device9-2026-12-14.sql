-- Owner 2026-12-14 (typed in main chat 9, ~12:02 Cairo): «اربطلي بصمة سمر على الداشبورد» — device k14pro-205, fingerprint user 9.
-- ONE transaction. Same effect as the HR button «ربط» (public.hr_presence_map): remove 9 from device_user_ignore, map 9 → Samar,
-- one clinic_people.audit row. The removed ignore row is kept inside that audit row (before_data) so the rollback restores it exactly.
-- Old punches are NOT touched. Every reader (live board, hr_attendance_today/range, the month conversion, the attendance report)
-- attributes punches at read time ONLY on days the person has a schedule (attendance_eval), so this script REFUSES if Samar has any
-- schedule on or before the last pre-December punch of user 9 — then the 301 old punches can never become her attendance.
-- Refuses too if: not exactly one Samar file, ended / doctor file, user 9 already mapped to someone, or Samar already mapped on this
-- device to another number. Rollback: hr-samar-device9-2026-12-14.rollback.sql. Check: hr-samar-device9-2026-12-14.check.sql.
begin;
set local lock_timeout = '5s';
do $s$
declare pid uuid; n int; old_last timestamptz; first_sched date; ign record; owner_id uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92';
begin
  perform pg_advisory_xact_lock(712251112);   -- the same lock hr_presence_map / hr_presence_ignore take
  select count(*) into n from clinic_people.people p join public.admins a on a.id = p.admin_id where a.id::text like 'd280f4db%';
  if n <> 1 then raise exception 'expected exactly 1 HR file for Samar (admin d280f4db…), found %', n; end if;
  select p.id into pid from clinic_people.people p join public.admins a on a.id = p.admin_id where a.id::text like 'd280f4db%';
  if exists (select 1 from clinic_people.people where id = pid and (status = 'ended' or kind = 'doctor')) then raise exception 'Samar file is ended or a doctor file'; end if;
  if not exists (select 1 from public.admins where id = owner_id) then raise exception 'owner admin id not found'; end if;
  if exists (select 1 from clinic_people.device_user_map where device_id = 'k14pro-205' and device_user_id = 9) then
    raise exception 'user 9 is already mapped — stop and check'; end if;
  if exists (select 1 from clinic_people.device_user_map where device_id = 'k14pro-205' and person_id = pid) then
    raise exception 'Samar is already mapped on k14pro-205 to another number — stop and check'; end if;
  -- the old punches must stay outside every day Samar has a schedule
  select max(ts) into old_last from clinic_people.device_punches
   where device_id = 'k14pro-205' and device_user_id = 9 and ts < timestamptz '2026-12-01 00:00+02';
  select min(valid_from) into first_sched from clinic_people.person_shifts where person_id = pid;
  if old_last is not null and first_sched is not null and first_sched <= (old_last at time zone 'Africa/Cairo')::date + 1 then
    raise exception 'Samar has a schedule from % — the old punches of user 9 (last %) could count as her attendance. Stop.', first_sched, old_last; end if;
  select * into ign from clinic_people.device_user_ignore where device_id = 'k14pro-205' and device_user_id = 9;
  delete from clinic_people.device_user_ignore where device_id = 'k14pro-205' and device_user_id = 9;
  insert into clinic_people.device_user_map(device_id, device_user_id, person_id, created_by) values ('k14pro-205', 9, pid, owner_id);
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
  values (owner_id, 'presence_map', pid,
    case when ign.device_id is null then null else jsonb_build_object('device_user_ignore', jsonb_build_object('device_id', ign.device_id,
      'device_user_id', ign.device_user_id, 'created_by', ign.created_by, 'created_at', ign.created_at)) end,
    jsonb_build_object('device_id', 'k14pro-205', 'device_user_id', 9, 'source', 'owner 2026-12-14 «اربطلي بصمة سمر على الداشبورد» via main chat 9',
      'old_punches_last', old_last, 'first_schedule', first_sched));
  raise notice 'linked: person % ; ignore row removed: % ; old punches last % ; first schedule %', pid, ign.device_id is not null, old_last, first_sched;
end $s$;
commit;
