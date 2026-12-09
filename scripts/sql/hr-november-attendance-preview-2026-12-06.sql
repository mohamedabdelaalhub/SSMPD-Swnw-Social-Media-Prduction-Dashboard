-- PREVIEW ONLY (always ROLLBACK): what «تحويل بصمات الشهر للمراجعة» (public.hr_attendance_from_punches) would create for
-- November 2026. Live read 2026-12-06: clinic_people.attendance has 0 rows for every month and clinic_people.imports is empty —
-- the button was never pressed, so payroll has no attendance yet (514 November punches, 16 device users).
-- The real step is the HR button (payroll workspace → «من البصمة») by an HR user; it creates PENDING attendance that a second HR
-- reviewer approves (four eyes). This file runs the same RPC as the owner inside a transaction, prints the summary and the rows
-- per employee, then ROLLS BACK. Never change the last line to COMMIT: the real run is the button (or the owner's word to main
-- chat for a COMMIT run as the HR actor the owner names).
begin;
do $$
declare uid uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92');
begin
  if uid is null then raise exception 'حساب المالك مالوش user_id'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
end $$;
create temp table _res on commit drop as select public.hr_attendance_from_punches(date '2026-11-01') as r;
select 'summary' as part, r->>'month' as month, r->>'through' as through, r->>'created' as created, r->>'already_recorded' as already,
       r->>'absent' as absent, r->>'late' as late, r->>'missing_exit' as missing_exit, r->'unmapped' as unmapped from _res;
select 'per_person' as part, p.code, p.full_name, p.department, count(*) as days,
       count(*) filter (where a.actual_start is null) as absent_days,
       count(*) filter (where a.actual_start > a.scheduled_start) as late_days,
       round(sum(extract(epoch from (coalesce(a.actual_end, a.actual_start) - a.actual_start)) / 3600)::numeric, 1) as hours
  from clinic_people.attendance a join clinic_people.people p on p.id = a.person_id
 where a.day between date '2026-11-01' and date '2026-11-30' group by p.code, p.full_name, p.department order by p.department, p.full_name;
rollback;
