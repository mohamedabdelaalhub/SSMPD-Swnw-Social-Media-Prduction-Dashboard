-- «تقرير الحضور والانصراف والجزاءات» reads the fingerprint (owner 2026-12-06 «موافق، ابدأ بالخمسة الأولى بالترتيب» on
-- docs/reports/2026-12-06-reports-audit-ar.md, fix 2). راجعت قرارات المالك.
--
-- Live 2026-12-06: clinic_people.attendance had 0 rows since 2026-11-01 while clinic_people.device_punches had 597, so the report
-- (which read only the HR-imported table) showed all zeros. It now evaluates the same source as the HR attendance screen
-- (public.hr_attendance_range): clinic_people.attendance_eval per day + the last exit punch.
--   * scheduled_days = days with a shift that already started (not upcoming), excluding leave and people without a fingerprint code;
--   * attended_days  = a first punch, or an approved mission covering the shift;
--   * absent_days    = status 'absent' (never 'unmapped': people without a fingerprint code are listed, not marked absent);
--   * late_days / late_minutes = status 'late' and not excused (approved permission / mission);
--   * early_minutes  = minutes between the last exit punch and the shift end (missions excluded), same formula as hr_attendance_range;
--   * overtime_minutes = APPROVED overtime requests, approved_minutes when the reviewer set it (was: requested minutes);
--   * deductions     = APPROVED deduction pay adjustments only (was: pending and rejected counted too);
--   * new keys leave_days, mission_days, unmapped_days (the screen ignores unknown keys).
-- Same signature and same result keys; the branch argument stays ignored (scope company), as before.
-- Rule 11: the previous body is kept as public.report_attendance_summary_before_punches (revoked from clients).
-- Rollback: supabase/rollbacks/20261206213000_report_attendance_from_punches.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.report_attendance_summary(date,date,uuid)') is null then raise exception 'طبّق مركز التقارير (الموجة 6) الأول'; end if;
  if to_regprocedure('public.report_attendance_summary_before_punches(date,date,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_people.attendance_eval(date,timestamptz)') is null then raise exception 'clinic_people.attendance_eval غير موجودة'; end if;
end $$;

alter function public.report_attendance_summary(date, date, uuid) rename to report_attendance_summary_before_punches;
revoke all on function public.report_attendance_summary_before_punches(date, date, uuid) from public, anon, authenticated;

create function public.report_attendance_summary(p_from date, p_to date, p_branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb; today date := (now() at time zone 'Africa/Cairo')::date; v_now timestamptz := now(); v_to date;
begin
  perform public.report_require('attendance_summary');
  perform public.report_check_period(p_from, p_to);
  v_to := least(p_to, today);
  with ev as (
    select g.d::date as day, e.person_id, e.exp_start, e.exp_end, e.first_in, e.status, coalesce(e.late_min, 0) late_min, coalesce(e.excused, false) excused
      from generate_series(p_from, v_to, interval '1 day') g(d), lateral clinic_people.attendance_eval(g.d::date, v_now) e
     where v_to >= p_from),
  x as (
    select ev.*, (select max(d.ts) from clinic_people.device_punches d
                    join clinic_people.device_user_map m on m.device_id = d.device_id and m.device_user_id = d.device_user_id
                   where m.person_id = ev.person_id and d.punch in (1, 5) and ev.first_in is not null
                     and d.ts >= ev.first_in and d.ts <= ev.exp_end + interval '6 hours') as last_out
      from ev),
  g as (
    select x.person_id, p.full_name, p.department,
           count(*) filter (where x.status not in ('upcoming', 'leave', 'unmapped')) scheduled_days,
           count(*) filter (where x.status not in ('upcoming', 'leave', 'unmapped') and (x.first_in is not null or x.status = 'mission')) attended_days,
           count(*) filter (where x.status = 'absent') absent_days,
           count(*) filter (where x.status = 'late' and not x.excused) late_days,
           coalesce(sum(x.late_min) filter (where x.status = 'late' and not x.excused), 0) late_minutes,
           coalesce(sum(floor(extract(epoch from (x.exp_end - x.last_out)) / 60))
                    filter (where x.status <> 'mission' and x.last_out is not null and x.last_out < x.exp_end), 0) early_minutes,
           count(*) filter (where x.status = 'leave') leave_days,
           count(*) filter (where x.status = 'mission') mission_days,
           count(*) filter (where x.status = 'unmapped') unmapped_days
      from x join clinic_people.people p on p.id = x.person_id
     group by x.person_id, p.full_name, p.department),
  ot as (select person_id, sum(coalesce(approved_minutes, minutes)) minutes from clinic_people.overtime_requests
          where status = 'approved' and day between p_from and p_to group by person_id),
  ded as (select person_id, sum(amount) amount from clinic_people.pay_adjustments
           where kind = 'deduction' and status = 'approved' and month between date_trunc('month', p_from)::date and p_to group by person_id),
  ids as (select person_id from g union select person_id from ot union select person_id from ded),
  r as (select i.person_id, coalesce(g.full_name, p.full_name) full_name, coalesce(g.department, p.department) department,
               coalesce(g.scheduled_days, 0) scheduled_days, coalesce(g.attended_days, 0) attended_days, coalesce(g.absent_days, 0) absent_days,
               coalesce(g.late_days, 0) late_days, coalesce(g.late_minutes, 0) late_minutes, coalesce(g.early_minutes, 0) early_minutes,
               coalesce(g.leave_days, 0) leave_days, coalesce(g.mission_days, 0) mission_days, coalesce(g.unmapped_days, 0) unmapped_days,
               coalesce(ot.minutes, 0) overtime_minutes, coalesce(ded.amount, 0) deductions
          from ids i join clinic_people.people p on p.id = i.person_id
          left join g on g.person_id = i.person_id left join ot on ot.person_id = i.person_id left join ded on ded.person_id = i.person_id)
  select jsonb_build_object('scope', 'company', 'source', 'fingerprint',
    'rows', coalesce((select jsonb_agg(to_jsonb(r) - 'person_id' order by absent_days desc, late_minutes desc, full_name) from r), '[]'::jsonb),
    'totals', (select jsonb_build_object('people', count(*), 'scheduled_days', coalesce(sum(scheduled_days), 0), 'attended_days', coalesce(sum(attended_days), 0),
              'absent_days', coalesce(sum(absent_days), 0), 'late_days', coalesce(sum(late_days), 0), 'late_minutes', coalesce(sum(late_minutes), 0),
              'early_minutes', coalesce(sum(early_minutes), 0), 'overtime_minutes', coalesce(sum(overtime_minutes), 0), 'deductions', coalesce(sum(deductions), 0),
              'leave_days', coalesce(sum(leave_days), 0), 'mission_days', coalesce(sum(mission_days), 0), 'unmapped_days', coalesce(sum(unmapped_days), 0)) from r))
    into v;
  return v;
end $$;
revoke all on function public.report_attendance_summary(date, date, uuid) from public, anon;
grant execute on function public.report_attendance_summary(date, date, uuid) to authenticated;

commit;
