-- READ ONLY. What is Hoda Hamdy's (EMP-000007) schedule and attendance on Friday 2026-11-27?
-- For main chat 7 after the #1127 dry-run stopped on «27/11 فيه وردية أسبوعية ثابتة بالفعل». Writes nothing.
begin transaction read only;

-- 1) the person
select '1_person' q, p.id, p.code, p.full_name, p.status, p.kind, p.department, p.admin_id
  from clinic_people.people p where p.code = 'EMP-000007';

-- 2) her weekly pattern (all days) valid on 27/11, the Friday row marked
select '2_weekly' q, ps.dow, (ps.dow = extract(dow from date '2026-11-27')::int) as is_27_11, ps.valid_from, ps.valid_to,
       t.name, t.start_time, t.end_time, t.grace_minutes, ps.created_at
  from clinic_people.person_shifts ps join clinic_people.people p on p.id = ps.person_id
  left join clinic_people.shift_templates t on t.id = ps.template_id
 where p.code = 'EMP-000007' and ps.valid_from <= date '2026-11-27' and (ps.valid_to is null or ps.valid_to >= date '2026-11-27')
 order by ps.dow, ps.valid_from desc;

-- 3) what the attendance engine says for 27/11 (evaluated as of 28/11 noon Cairo)
select '3_eval' q, e.template_name, to_char(e.exp_start at time zone 'Africa/Cairo', 'HH24:MI') exp_start,
       to_char(e.exp_end at time zone 'Africa/Cairo', 'HH24:MI') exp_end, to_char(e.first_in at time zone 'Africa/Cairo', 'HH24:MI') first_in,
       e.status, e.late_min, e.excused
  from clinic_people.attendance_eval(date '2026-11-27', timestamptz '2026-11-28 12:00+02') e
  join clinic_people.people p on p.id = e.person_id where p.code = 'EMP-000007';

-- 4) raw fingerprint punches 26/11 18:00 → 28/11 06:00 Cairo
select '4_punches' q, to_char(d.ts at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') at_cairo, d.punch, d.device_id
  from clinic_people.device_punches d
  join clinic_people.device_user_map m on m.device_id = d.device_id and m.device_user_id = d.device_user_id
  join clinic_people.people p on p.id = m.person_id
 where p.code = 'EMP-000007' and d.ts >= timestamptz '2026-11-26 18:00+02' and d.ts < timestamptz '2026-11-28 06:00+02'
 order by d.ts;

-- 5) the payroll attendance row for 27/11 (if loaded) and its review status
select '5_attendance' q, a.status, to_char(a.scheduled_start at time zone 'Africa/Cairo', 'HH24:MI') sched_start,
       to_char(a.scheduled_end at time zone 'Africa/Cairo', 'HH24:MI') sched_end,
       to_char(a.actual_start at time zone 'Africa/Cairo', 'HH24:MI') act_start, to_char(a.actual_end at time zone 'Africa/Cairo', 'HH24:MI') act_end, a.note
  from clinic_people.attendance a join clinic_people.people p on p.id = a.person_id
 where p.code = 'EMP-000007' and a.day = date '2026-11-27';

-- 6) anything else on that day: swaps, day shifts (any state), flex link, leave, closure
select '6_other' q,
  (select count(*) from clinic_people.shift_overrides o where o.person_id = p.id and o.day = date '2026-11-27' and o.active) swaps,
  (select count(*) from clinic_people.day_shifts s where s.person_id = p.id and s.day = date '2026-11-27') day_shifts_any,
  (clinic_people.flex_link_on(p.id, date '2026-11-27')).id is not null as doctor_linked,
  exists (select 1 from clinic_people.requests r where r.person_id = p.id and r.status = 'approved' and date '2026-11-27' between r.from_date and r.to_date) approved_request,
  clinic_people.center_closed_on(date '2026-11-27') center_closed
  from clinic_people.people p where p.code = 'EMP-000007';

rollback;
