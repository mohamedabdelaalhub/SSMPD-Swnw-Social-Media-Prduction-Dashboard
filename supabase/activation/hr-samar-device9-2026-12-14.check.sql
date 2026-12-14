-- READ-ONLY. Owner 2026-12-14 «اربطلي بصمة سمر على الداشبورد». Run BEFORE and AFTER hr-samar-device9-2026-12-14.sql.
-- Changes nothing (one transaction ending in ROLLBACK).
begin;
set transaction read only;
-- 1. Samar: the login (admin id starts d280f4db) and her HR file(s)
select a.id as admin_id, a.name, a.role, a.active from public.admins a where a.id::text like 'd280f4db%';
select p.id as person_id, p.code, p.full_name, p.kind, p.status, p.start_date, p.branch_id, p.admin_id
  from clinic_people.people p join public.admins a on a.id = p.admin_id where a.id::text like 'd280f4db%';
-- 2. device k14pro-205 / user 9: ignore row, map row, any OTHER map row for Samar
select 'ignore' as what, i.* from clinic_people.device_user_ignore i where i.device_id = 'k14pro-205' and i.device_user_id = 9;
select 'map_9' as what, m.*, p.full_name from clinic_people.device_user_map m left join clinic_people.people p on p.id = m.person_id
 where m.device_id = 'k14pro-205' and m.device_user_id = 9;
select 'map_samar' as what, m.* from clinic_people.device_user_map m join clinic_people.people p on p.id = m.person_id
  join public.admins a on a.id = p.admin_id where a.id::text like 'd280f4db%';
-- 3. punches of user 9 by Cairo month + today's
select to_char(ts at time zone 'Africa/Cairo', 'YYYY-MM') as month, count(*) as punches, min(ts) as first_ts, max(ts) as last_ts
  from clinic_people.device_punches where device_id = 'k14pro-205' and device_user_id = 9 group by 1 order by 1;
select id, ts at time zone 'Africa/Cairo' as cairo_time, punch, received_at from clinic_people.device_punches
 where device_id = 'k14pro-205' and device_user_id = 9 and ts >= (date_trunc('day', now() at time zone 'Africa/Cairo') at time zone 'Africa/Cairo') order by ts;
-- 4. her schedules (old punches only count on days she has a schedule) + attendance rows already stored
select s.* from clinic_people.person_shifts s join clinic_people.people p on p.id = s.person_id join public.admins a on a.id = p.admin_id
 where a.id::text like 'd280f4db%' order by s.valid_from;
select count(*) as attendance_rows, min(day) as first_day, max(day) as last_day from clinic_people.attendance t
  join clinic_people.people p on p.id = t.person_id join public.admins a on a.id = p.admin_id where a.id::text like 'd280f4db%';
-- 5. today's verdict for her (after the link: first_in / status should come from user 9)
select e.* from clinic_people.attendance_eval((now() at time zone 'Africa/Cairo')::date, now()) e
  join clinic_people.people p on p.id = e.person_id join public.admins a on a.id = p.admin_id where a.id::text like 'd280f4db%';
rollback;
