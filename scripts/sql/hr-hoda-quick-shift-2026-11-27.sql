-- Confirm Hoda Hamdy's (EMP-000007) manual one-day shift on 2026-11-27, 13:30 → 21:30 Cairo.
-- Owner 2026-12-04 (via main chat 7): «وردية هدى حمدي اليدوية يوم 27/11 (من 1:30 لـ9:30): موافق نأكدها».
--
-- Why not the RPC: public.hr_day_shift('quick_save') refuses days older than 3 days («مينفعش تحط وردية لأكتر من 3 أيام
-- فاتوا»), and it needs my_admin_id() (null when run as postgres). This script writes exactly the row quick_save writes
-- (clinic_people.day_shifts, source 'quick', period 1, grace 10) and re-checks the same guards:
-- not a center closure, no approved leave, no active swap, no active day shift, no fixed weekly shift that day.
-- extra: like quick_save, true only when 27/11 is her weekly rest day — the owner's default «يوم إضافي» (2026-11-27).
-- created_by = the first active primary super admin (HR action recorded on the owner's order); the note carries the order.
-- Nothing else is touched: attendance / lateness / payroll read day_shifts live (attendance_eval, hr_payroll_calculate).
--
-- Idempotent: if an active quick shift with the same times already exists → notice, nothing inserted.
-- Any other active day shift that day → exception (needs a human look).
-- ENDS IN ROLLBACK. To apply: change the last line to COMMIT (main chat only, after the dry-run).
begin;

-- before
select 'before' as step, p.code, p.full_name, p.status, s.id, s.source, s.active, s.extra,
       to_char(s.start_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') as start_cairo,
       to_char(s.end_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') as end_cairo
  from clinic_people.people p
  left join clinic_people.day_shifts s on s.person_id = p.id and s.day = date '2026-11-27'
 where p.code = 'EMP-000007';

do $$
declare
  pid uuid; nm text; d date := date '2026-11-27';
  sa timestamptz := (date '2026-11-27' + time '13:30') at time zone 'Africa/Cairo';
  ea timestamptz := (date '2026-11-27' + time '21:30') at time zone 'Africa/Cairo';
  maker uuid; ws record; lk clinic_people.flex_links; ex boolean := false; x clinic_people.day_shifts;
begin
  select id, full_name into pid, nm from clinic_people.people where code = 'EMP-000007' and status <> 'ended' and kind <> 'doctor';
  if pid is null then raise exception 'EMP-000007 مش موجودة أو خلصت خدمتها'; end if;
  if nm !~ 'هد[ىي]' then raise exception 'EMP-000007 اسمها % — مش هدى حمدي، وقف', nm; end if;

  perform pg_advisory_xact_lock(hashtext('hr_day_shift:' || pid::text || d::text));

  select * into x from clinic_people.day_shifts where person_id = pid and day = d and active order by period limit 1;
  if found then
    if x.source = 'quick' and x.start_at = sa and x.end_at = ea then
      raise notice 'already confirmed: day_shift % (extra=%), nothing inserted', x.id, x.extra; return;
    end if;
    raise exception 'اليوم ده فيه وردية تانية بالفعل (% % → %) — راجعها قبل أي حاجة', x.source, x.start_at, x.end_at;
  end if;

  if clinic_people.center_closed_on(d) then raise exception 'المركز مقفول 27/11 (أجازة رسمية)'; end if;
  if exists (select 1 from clinic_people.requests r where r.person_id = pid and r.kind = 'leave' and r.status = 'approved'
              and d between r.from_date and r.to_date) then raise exception 'عندها إجازة معتمدة 27/11'; end if;
  if exists (select 1 from clinic_people.shift_overrides o where o.person_id = pid and o.day = d and o.active) then
    raise exception '27/11 فيه تبديل وردية'; end if;

  lk := clinic_people.flex_link_on(pid, d);
  select w.scheduled, w.template_id into ws from clinic_people.weekly_slot(pid, d) w;
  if lk.id is null and ws.scheduled and ws.template_id is not null then raise exception '27/11 فيه وردية أسبوعية ثابتة بالفعل'; end if;
  if lk.id is null and ws.scheduled and ws.template_id is null then ex := true; end if;  -- rest day → owner default «يوم إضافي»

  select a.id into maker from public.admins a where a.active and a.role = 'super_admin' order by a.created_at limit 1;
  if maker is null then raise exception 'مفيش سوبر أدمن فعال'; end if;

  insert into clinic_people.day_shifts(person_id, day, period, start_at, end_at, grace_minutes, source, extra, note, created_by)
  values (pid, d, 1, sa, ea, 10, 'quick', ex,
          'وردية يدوية 27/11 13:30–21:30 — تأكيد بأمر المالك 2026-12-04 «موافق نأكدها»', maker)
  returning * into x;
  raise notice 'inserted day_shift % (extra=%)', x.id, x.extra;
end $$;

-- after
select 'after' as step, p.code, s.id, s.source, s.period, s.active, s.extra, s.grace_minutes, s.note,
       to_char(s.start_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') as start_cairo,
       to_char(s.end_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') as end_cairo,
       (select a.email from public.admins a where a.id = s.created_by) as created_by
  from clinic_people.people p
  join clinic_people.day_shifts s on s.person_id = p.id and s.day = date '2026-11-27' and s.active
 where p.code = 'EMP-000007';

-- checks (all t)
select 'one_active_quick_shift' as check, count(*) = 1 as ok
  from clinic_people.day_shifts s join clinic_people.people p on p.id = s.person_id
 where p.code = 'EMP-000007' and s.day = date '2026-11-27' and s.active and s.source = 'quick'
   and s.start_at = (date '2026-11-27' + time '13:30') at time zone 'Africa/Cairo'
   and s.end_at = (date '2026-11-27' + time '21:30') at time zone 'Africa/Cairo';

rollback;
