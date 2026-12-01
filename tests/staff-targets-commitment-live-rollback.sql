-- Live rollback test for 20261201200000_staff_targets_commitment.sql («التارجت والالتزام», owner 2026-12-01, rule 9).
-- Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK — nothing is kept (no deduction reaches payroll).
-- With the REAL accounts of each role (public RPCs, request.jwt.claims + role authenticated):
--   0) the migration body applies on live; the REAL nightly scan runs on the current quarter (live shifts, punches, leave, closures);
--      the real card (reception / nursing / customer service) and board (general manager / super admin / owner / HR) answer;
--   1) refused: board + decisions + settings for reception, nursing, customer service and a role without rights; the card for a role
--      that has none; deciding one's own case;
--   2) a controlled quarter (Q1 2026, before the system started): the day cache of three real employees is filled by the test and the
--      daily «حالات» come from a test table (staff_day_counts swapped INSIDE this transaction only):
--        reception: 3 zero work days ×3 → warning 1, warning 2, then a proposed one-day deduction; then a whole week of zero → the
--        4th event becomes TWO days (not 3); nursing: 2 zero days + an approved leave day + a working day → NO event (leave not counted);
--        customer service: 3 events in Q1, then Q2 starts again from warning 1 (quarterly reset);
--   3) decisions: «اتبلّغ» (HR or owner), approve without a pay rule → refused with the HR message, with a test pay rule → a pending
--      pay_adjustments row COMMIT-…, monthly cap (owner setting) → refused with «CAP» until confirmed, reject needs a reason;
--   4) targets and incentives: owner sets (approved at once), general manager proposes (pending) and cannot approve, owner approves;
--   5) the rollback body restores the reports-center functions and drops everything.
-- Output: one table (step, ok, detail); a step that did not run = false. No patient data.
do $g$ begin
  if to_regclass('public.staff_commitment_events') is not null then raise exception '20261201200000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;

-- ===== migration body (20261201200000_staff_targets_commitment.sql) =====

do $$ begin
  if to_regclass('public.staff_commitment_events') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.report_targets') is null or to_regprocedure('public.report_targets_admin(text,jsonb)') is null
     or to_regprocedure('public.report_metric_actual(text,date,uuid,uuid,text,text)') is null
     or to_regprocedure('public.report_metric_meta(text)') is null then
    raise exception 'طبّق مركز التقارير (20261120010000) أولًا'; end if;
  if to_regprocedure('clinic_people.attendance_eval(date,timestamptz)') is null or to_regclass('clinic_people.pay_adjustments') is null
     or to_regprocedure('clinic_people.manage()') is null then raise exception 'طبّق الحضور والمرتبات أولًا'; end if;
  if to_regprocedure('clinic_reception.business_day(timestamptz)') is null then raise exception 'طبّق يوم العمل (20261127340000) أولًا'; end if;
  if to_regprocedure('clinic_reception.lead_booking_agent(uuid)') is null or to_regprocedure('clinic_reception.lead_revenue_rows(date,date)') is null then
    raise exception 'طبّق إيراد خدمة العملاء (20261201110000) أولًا'; end if;
end $$;

-- saved definitions for the rollback (anchored patches below)
create table public.staff_targets_saved_defs(sig text primary key, def text not null, saved_at timestamptz not null default now());
alter table public.staff_targets_saved_defs enable row level security;
revoke all on public.staff_targets_saved_defs from public, anon, authenticated;
insert into public.staff_targets_saved_defs(sig, def)
select s, pg_get_functiondef(s::regprocedure) from unnest(array['public.report_metric_meta(text)',
  'public.report_metric_actual(text,date,uuid,uuid,text,text)', 'public.report_targets_admin(text,jsonb)']) s;
insert into public.staff_targets_saved_defs(sig, def)
select 'report_targets_metric_check', pg_get_constraintdef(c.oid) from pg_constraint c
 where c.conrelid = 'public.report_targets'::regclass and c.contype = 'c' and pg_get_constraintdef(c.oid) like '%campaign_cost_per_booking%'
   and pg_get_constraintdef(c.oid) like '%lead_first_response_minutes%';

-- 1) six new metrics on report_targets
do $$ declare c record; n int := 0; begin
  for c in select conname from pg_constraint where conrelid = 'public.report_targets'::regclass and contype = 'c'
            and pg_get_constraintdef(oid) like '%lead_first_response_minutes%' and pg_get_constraintdef(oid) like '%metric%' loop
    execute format('alter table public.report_targets drop constraint %I', c.conname); n := n + 1;
  end loop;
  if n <> 1 then raise exception 'قيد المؤشرات على report_targets مش زي المتوقع (%)', n; end if;
end $$;
alter table public.report_targets add constraint report_targets_metric_check check (metric in ('branch_revenue', 'branch_visits', 'new_leads',
  'cost_per_lead', 'bookings', 'lead_attempts', 'leads_booked', 'lead_first_response_minutes', 'campaign_cost_per_booking',
  'reception_arrivals', 'reception_collected', 'nursing_services', 'nursing_revenue', 'cs_lead_attempts', 'cs_revenue'));

-- 2) settings, incentives, day cache, events
create table public.staff_commitment_settings(
  id boolean primary key default true check (id),
  quiet_day_visits integer check (quiet_day_visits is null or quiet_day_visits between 1 and 100000),
  deduction_cap_days numeric(4,1) check (deduction_cap_days is null or deduction_cap_days between 0.5 and 31),
  week_calendar_days integer not null default 7 check (week_calendar_days between 5 and 14),
  start_day date not null default '2026-12-06',  -- the dashboard's clean start day (OWNER-DECISIONS); nothing before it is counted
  enabled_depts text[] not null default array['reception', 'nursing', 'customer_service']
    check (enabled_depts <@ array['reception', 'nursing', 'customer_service']),
  incentive_basis text not null default 'both' check (incentive_basis in ('both', 'count', 'amount')),
  updated_by uuid references public.admins(id), updated_at timestamptz, reason text);
insert into public.staff_commitment_settings(id) values (true);

create table public.staff_target_incentives(
  id uuid primary key default gen_random_uuid(),
  dept text not null check (dept in ('reception', 'nursing', 'customer_service', 'center')),
  tier integer not null check (tier in (100, 110, 120)),
  amount numeric(14,2) not null check (amount >= 0 and amount::text not in ('NaN', 'Infinity')),
  note text not null default '' check (length(note) <= 300),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  proposed_by uuid references public.admins(id), proposed_at timestamptz not null default now(),
  approved_by uuid references public.admins(id), approved_at timestamptz);
create unique index staff_target_incentives_uq on public.staff_target_incentives(dept, tier) where status <> 'rejected';

create table public.staff_commit_days(day date primary key, center_visits integer not null default 0, quiet boolean not null default false,
  computed_at timestamptz not null default now());
create table public.staff_commit_day_status(day date not null, person_id uuid not null references clinic_people.people(id) on delete cascade,
  status text not null check (status in ('work', 'absent', 'leave', 'mission', 'quiet', 'unknown')), primary key (day, person_id));

create table public.staff_commitment_events(
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references clinic_people.people(id),
  admin_id uuid not null references public.admins(id),
  dept text not null check (dept in ('reception', 'nursing', 'customer_service')),
  quarter_start date not null check (extract(day from quarter_start) = 1 and extract(month from quarter_start)::int in (1, 4, 7, 10)),
  streak_start date not null, from_day date not null, to_day date not null, work_days integer not null check (work_days >= 3),
  occurrence integer not null check (occurrence >= 1),
  kind text not null check (kind in ('streak', 'week')),
  action text not null check (action in ('verbal_warning', 'deduction')),
  days numeric(3,1) not null default 0 check (days >= 0 and days <= 2),
  status text not null check (status in ('pending', 'notified', 'proposed', 'approved', 'rejected', 'cancelled')),
  decided_by uuid references public.admins(id), decided_at timestamptz, decision_note text,
  amount numeric(14,2), over_cap boolean not null default false,
  pay_adjustment_id uuid references clinic_people.pay_adjustments(id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  check (to_day >= from_day and from_day >= streak_start),
  check ((action = 'verbal_warning') = (days = 0)),
  check ((action = 'verbal_warning' and status in ('pending', 'notified', 'cancelled')) or (action = 'deduction' and status in ('proposed', 'approved', 'rejected', 'cancelled'))));
create unique index staff_commitment_events_uq on public.staff_commitment_events(person_id, streak_start, kind);
create index staff_commitment_events_open on public.staff_commitment_events(status) where status in ('pending', 'proposed');

alter table public.staff_commitment_settings enable row level security;
alter table public.staff_target_incentives enable row level security;
alter table public.staff_commit_days enable row level security;
alter table public.staff_commit_day_status enable row level security;
alter table public.staff_commitment_events enable row level security;
revoke all on public.staff_commitment_settings, public.staff_target_incentives, public.staff_commit_days, public.staff_commit_day_status,
  public.staff_commitment_events from public, anon, authenticated;

-- 3) helpers (internal)
create function public.staff_target_dept(p_admin uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select d from (select 'reception' d, 1 o union all select 'nursing', 2 union all select 'customer_service', 3) x
   where exists (select 1 from public.admins a where a.id = p_admin and a.role = x.d)
      or exists (select 1 from public.admin_extra_roles r where r.admin_id = p_admin and r.role = x.d)
   order by (select case when a.role = x.d then 0 else 1 end from public.admins a where a.id = p_admin), o
   limit 1
$$;

create function public.staff_targets_can_manage() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (coalesce(clinic_people.manage(), false) or public.report_target_is_approver())
$$;

-- business-day bounds as timestamps (index friendly)
create function public.staff_bd_lo(p_day date) returns timestamptz language sql stable security definer set search_path = pg_catalog, public as $$
  select (p_day::timestamp + (clinic_reception.business_day_cutoff() - time '00:00')) at time zone 'Africa/Cairo'
$$;

-- «حالات» per admin per business day (the three departments)
create function public.staff_day_counts(p_from date, p_to date)
returns table(admin_id uuid, dept text, day date, n bigint)
language sql stable security definer set search_path = pg_catalog, public as $$
  select v.opened_by, 'reception', clinic_reception.business_day(v.opened_at), count(*)
    from clinic_reception.visits v join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live'
   where v.opened_at >= public.staff_bd_lo(p_from) and v.opened_at < public.staff_bd_lo(p_to + 1)
   group by 1, 3
  union all
  select o.executed_by, 'nursing', clinic_reception.business_day(o.completed_at), count(*)
    from clinic_reception.orders o join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
   where o.status = 'completed' and o.executed_by is not null
     and o.completed_at >= public.staff_bd_lo(p_from) and o.completed_at < public.staff_bd_lo(p_to + 1)
   group by 1, 3
  union all
  select la.employee_id, 'customer_service', clinic_reception.business_day(la.attempt_date), count(*)
    from public.lead_attempts la
   where la.employee_id is not null and la.attempt_date >= public.staff_bd_lo(p_from) and la.attempt_date < public.staff_bd_lo(p_to + 1)
   group by 1, 3
$$;

-- count / amount for one person and a business-day range
create function public.staff_metric_actual(p_metric text, p_from date, p_to date, p_admin uuid) returns numeric
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v numeric; lo timestamptz := public.staff_bd_lo(p_from); hi timestamptz := public.staff_bd_lo(p_to + 1);
begin
  if p_metric = 'reception_arrivals' then
    select count(*) into v from clinic_reception.visits x join clinic_reception.workspaces w on w.id = x.workspace_id and w.mode = 'live'
     where x.opened_by = p_admin and x.opened_at >= lo and x.opened_at < hi;
  elsif p_metric = 'reception_collected' then
    select coalesce(sum(p.amount), 0) into v from clinic_reception.payments p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
     where p.created_by = p_admin and p.created_at >= lo and p.created_at < hi;
  elsif p_metric = 'nursing_services' then
    select count(*) into v from clinic_reception.orders o join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
     where o.status = 'completed' and o.executed_by = p_admin and o.completed_at >= lo and o.completed_at < hi;
  elsif p_metric = 'nursing_revenue' then
    select coalesce(sum(o.net_revenue), 0) into v from clinic_reception.orders o join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
     where o.status = 'completed' and o.executed_by = p_admin and o.completed_at >= lo and o.completed_at < hi;
  elsif p_metric = 'cs_lead_attempts' then
    select count(*) into v from public.lead_attempts la where la.employee_id = p_admin and la.attempt_date >= lo and la.attempt_date < hi;
  elsif p_metric = 'cs_revenue' then
    select coalesce(sum(r.collected), 0) into v from clinic_reception.lead_revenue_rows(p_from, p_to) r
      left join public.leads l on l.id = r.lead_id
     where coalesce(clinic_reception.lead_booking_agent(r.appointment_id), l.assigned_to) = p_admin;
  elsif p_metric = 'branch_visits' then
    select count(distinct visit_id) into v from public.report_orders(p_from, p_to, null);
  elsif p_metric = 'branch_revenue' then
    select coalesce(sum(net), 0) into v from public.report_orders(p_from, p_to, null);
  end if;
  return coalesce(v, 0);
end $$;

-- one day, everyone with a shift: work / absent / leave (includes center closures) / mission / quiet / unknown
create function public.staff_eval_day(p_day date) returns table(person_id uuid, status text)
language sql stable security definer set search_path = pg_catalog, public as $$
  with st as (select s.quiet_day_visits from public.staff_commitment_settings s where s.id),
  cv as (select count(*) n from clinic_reception.visits v join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live'
          where v.opened_at >= public.staff_bd_lo(p_day) and v.opened_at < public.staff_bd_lo(p_day + 1)),
  q as (select (p_day < clinic_reception.business_day(now()) and st.quiet_day_visits is not null and cv.n < st.quiet_day_visits) quiet from st, cv)
  select e.person_id,
    case when e.status in ('on_time', 'late', 'upcoming', 'waiting')
              or (e.status = 'unmapped' and (p_day >= clinic_reception.business_day(now()) or exists (select 1 from clinic_people.attendance a
                    where a.person_id = e.person_id and a.day = p_day and a.status <> 'rejected' and a.actual_start is not null)))
           then case when q.quiet then 'quiet' else 'work' end
         when e.status = 'absent' then 'absent'
         when e.status = 'leave' then 'leave'
         when e.status = 'mission' then 'mission'
         else 'unknown' end
    from clinic_people.attendance_eval(p_day, now()) e cross join q
$$;

-- a range: past days from the nightly cache when present, the rest evaluated now
create function public.staff_status_range(p_from date, p_to date) returns table(day date, person_id uuid, status text)
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d date; today date := clinic_reception.business_day(now());
begin
  if p_to < p_from or p_to - p_from > 31 then raise exception 'المدة لازم تكون شهر أو أقل'; end if;
  d := p_from;
  while d <= p_to loop
    if d < today and exists (select 1 from public.staff_commit_days c where c.day = d) then
      return query select s.day, s.person_id, s.status from public.staff_commit_day_status s where s.day = d;
    else
      return query select d, e.person_id, e.status from public.staff_eval_day(d) e;
    end if;
    d := d + 1;
  end loop;
end $$;

-- the approved target of one metric for one month: the person's own, else his role's, else the latest approved earlier month
create function public.staff_target_for(p_metric text, p_month date, p_admin uuid, p_role text) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select t.target from public.report_targets t
   where t.metric = p_metric and t.status = 'approved' and t.month <= p_month and t.campaign_code is null
     and ((p_admin is not null and t.admin_id = p_admin) or (p_role is not null and t.role = p_role and t.admin_id is null)
          or (p_admin is null and p_role is null and t.admin_id is null and t.role is null and t.branch_id is null))
   order by t.month desc, (t.admin_id is not null) desc
   limit 1
$$;

create function public.staff_dept_metrics(p_dept text) returns text[] language sql immutable as $$
  select case p_dept when 'reception' then array['reception_arrivals', 'reception_collected']
                     when 'nursing' then array['nursing_services', 'nursing_revenue']
                     when 'customer_service' then array['cs_lead_attempts', 'cs_revenue']
                     when 'center' then array['branch_visits', 'branch_revenue'] end
$$;

create function public.staff_dept_label(p_dept text) returns text language sql immutable as $$
  select case p_dept when 'reception' then 'الاستقبال' when 'nursing' then 'التمريض' when 'customer_service' then 'خدمة العملاء'
                     when 'center' then 'إدارة المركز' end
$$;

-- pay value of one deduction day: pay_rules.absence_day of the approved rule covering the month (same predicate as payroll)
create function public.staff_day_deduction_value(p_person uuid, p_month date) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select r.absence_day from clinic_people.pay_rules r
   where r.person_id = p_person and r.status = 'approved' and date_trunc('month', p_month)::date >= r.valid_from
     and (date_trunc('month', p_month) + interval '1 month' - interval '1 day')::date <= r.valid_to
   order by r.valid_from desc limit 1
$$;

-- people the commitment rule applies to
create function public.staff_commit_people() returns table(person_id uuid, admin_id uuid, dept text, name text)
language sql stable security definer set search_path = pg_catalog, public as $$
  select p.id, p.admin_id, d.dept, coalesce(a.name, p.full_name)
    from clinic_people.people p join public.admins a on a.id = p.admin_id and a.active
    cross join lateral (select public.staff_target_dept(p.admin_id) dept) d
   where p.status <> 'ended' and p.kind <> 'doctor' and d.dept is not null
     and d.dept = any ((select s.enabled_depts from public.staff_commitment_settings s where s.id)::text[])
$$;

-- 4) the nightly scan: rebuild the quarter's day cache up to p_day, then derive the events (idempotent)
create function public.staff_commitment_scan(p_day date default null, p_rebuild boolean default true) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare d_end date := coalesce(p_day, clinic_reception.business_day(now()) - 1);
        q0 date := date_trunc('quarter', d_end)::date; d date; wk int; pr record; dy record;
        v_start date; v_len int; occ int; ev public.staff_commitment_events%rowtype;
        created int := 0; upgraded int := 0; cancelled int := 0; seen uuid[] := '{}'; v_id uuid; v_days numeric; d0 date;
begin
  if d_end >= clinic_reception.business_day(now()) then raise exception 'الفحص للأيام اللي خلصت بس'; end if;
  select week_calendar_days, greatest(q0, start_day) into wk, d0 from public.staff_commitment_settings where id;
  if d0 > d_end then return jsonb_build_object('from', d0, 'to', d_end, 'created', 0, 'upgraded', 0, 'cancelled', 0, 'note', 'قبل يوم البدء'); end if;
  -- day cache of the quarter (older days stay cached); p_rebuild false = use the cache as it is (tests)
  d := case when p_rebuild then d0 else d_end + 1 end;
  while d <= d_end loop
    delete from public.staff_commit_day_status where day = d;
    insert into public.staff_commit_day_status(day, person_id, status) select d, e.person_id, e.status from public.staff_eval_day(d) e
      on conflict do nothing;
    insert into public.staff_commit_days(day, center_visits, quiet, computed_at)
    select d, (select count(*) from clinic_reception.visits v join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live'
                where v.opened_at >= public.staff_bd_lo(d) and v.opened_at < public.staff_bd_lo(d + 1)),
           exists (select 1 from public.staff_commit_day_status s where s.day = d and s.status = 'quiet'), now()
    on conflict (day) do update set center_visits = excluded.center_visits, quiet = excluded.quiet, computed_at = now();
    d := d + 1;
  end loop;
  create temp table if not exists _staff_commit_counts(admin_id uuid, dept text, day date, n bigint) on commit drop;
  delete from _staff_commit_counts;
  insert into _staff_commit_counts select * from public.staff_day_counts(d0, d_end);
  -- events, person by person, work day by work day (days off, leave, absence, closures and quiet days are skipped, not breaks)
  for pr in select * from public.staff_commit_people() loop
    v_start := null; v_len := 0; occ := 0;
    for dy in
      select s.day, coalesce((select sum(c.n) from _staff_commit_counts c where c.admin_id = pr.admin_id and c.dept = pr.dept and c.day = s.day), 0) n
        from public.staff_commit_day_status s
       where s.person_id = pr.person_id and s.day between d0 and d_end and s.status = 'work'
       order by s.day
    loop
      if dy.n > 0 then v_start := null; v_len := 0; continue; end if;
      if v_start is null then v_start := dy.day; v_len := 0; end if;
      v_len := v_len + 1;
      if v_len = 3 then
        occ := occ + 1;
        select * into ev from public.staff_commitment_events e where e.person_id = pr.person_id and e.streak_start = v_start and e.kind = 'streak';
        if ev.id is null then
          insert into public.staff_commitment_events(person_id, admin_id, dept, quarter_start, streak_start, from_day, to_day, work_days, occurrence, kind, action, days, status)
          values (pr.person_id, pr.admin_id, pr.dept, q0, v_start, v_start, dy.day, 3, occ, 'streak',
                  case when occ <= 2 then 'verbal_warning' else 'deduction' end, case when occ <= 2 then 0 else 1 end,
                  case when occ <= 2 then 'pending' else 'proposed' end)
          returning id into v_id;
          created := created + 1; seen := seen || v_id;
        else
          if ev.status = 'cancelled' then  -- true again
            update public.staff_commitment_events set occurrence = occ, action = case when occ <= 2 then 'verbal_warning' else 'deduction' end,
                   days = case when occ <= 2 then 0 else 1 end, status = case when occ <= 2 then 'pending' else 'proposed' end,
                   to_day = dy.day, work_days = 3, decision_note = null, updated_at = now() where id = ev.id;
          end if;
          seen := seen || ev.id;
        end if;
      end if;
      if v_len >= 3 and dy.day - v_start + 1 >= wk then
        -- a whole week of the employee's own shifts with zero: two days INSTEAD of one (the same streak's event is upgraded)
        select * into ev from public.staff_commitment_events e where e.person_id = pr.person_id and e.streak_start = v_start and e.kind = 'streak';
        if ev.status in ('pending', 'proposed') then
          update public.staff_commitment_events set action = 'deduction', days = 2, status = 'proposed', to_day = dy.day, work_days = v_len, updated_at = now()
           where id = ev.id and (days <> 2 or to_day <> dy.day);
          if found then upgraded := upgraded + 1; end if;
        else
          v_days := 2 - case when ev.status = 'approved' then ev.days else 0 end;
          select id into v_id from public.staff_commitment_events e where e.person_id = pr.person_id and e.streak_start = v_start and e.kind = 'week';
          if v_id is null and v_days > 0 then
            insert into public.staff_commitment_events(person_id, admin_id, dept, quarter_start, streak_start, from_day, to_day, work_days, occurrence, kind, action, days, status)
            values (pr.person_id, pr.admin_id, pr.dept, q0, v_start, v_start, dy.day, v_len, occ, 'week', 'deduction', v_days, 'proposed')
            returning id into v_id;
            created := created + 1;
          end if;
          if v_id is not null then seen := seen || v_id; end if;
        end if;
        v_start := null; v_len := 0;  -- the week closes the streak
      end if;
    end loop;
  end loop;
  -- undecided events of this quarter that are no longer true (leave approved later, a late correction) → cancelled
  update public.staff_commitment_events e set status = 'cancelled', decision_note = 'اتلغى أوتوماتيك: الأيام اتغيرت (إجازة أو تصحيح)', updated_at = now()
   where e.quarter_start = q0 and e.status in ('pending', 'proposed') and e.to_day <= d_end and not (e.id = any (seen));
  get diagnostics cancelled = row_count;
  return jsonb_build_object('from', q0, 'to', d_end, 'created', created, 'upgraded', upgraded, 'cancelled', cancelled);
end $$;

-- the proration factor of one month for one person: work days / days with a shift (1 when nothing is known)
create function public.staff_person_factor(p_person uuid, p_month date) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when count(*) filter (where s.status in ('work', 'absent', 'leave', 'mission', 'quiet')) > 0
              then round(count(*) filter (where s.status = 'work')::numeric / count(*) filter (where s.status in ('work', 'absent', 'leave', 'mission', 'quiet')), 4)
              else 1 end
    from public.staff_status_range(date_trunc('month', p_month)::date, (date_trunc('month', p_month) + interval '1 month' - interval '1 day')::date) s
   where s.person_id = p_person
$$;

-- 5) the employee card
create function public.staff_targets_my(p_period text default 'month', p_day date default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v_dept text; per uuid; today date := clinic_reception.business_day(now());
        ref date := coalesce(p_day, clinic_reception.business_day(now())); m0 date := date_trunc('month', ref)::date; m1 date;
        f date; t date; mm date; n_work int; n_sched int; n_leave int; n_abs int; n_quiet int; n_elapsed int; factor numeric; metric text;
        tgt numeric; tgt_m numeric; act numeric; v_exp numeric; out_metrics jsonb := '[]'; ach numeric; ach_min numeric := null; basis text;
        q0 date := date_trunc('quarter', ref)::date; metrics text[];
begin
  if me is null then raise exception 'سجّل دخولك الأول' using errcode = '42501'; end if;
  v_dept := public.staff_target_dept(me);
  if v_dept is null then raise exception 'كارت التارجت للاستقبال والتمريض وخدمة العملاء بس' using errcode = '42501'; end if;
  if coalesce(p_period, 'month') not in ('month', 'quarter', 'year') then raise exception 'اختار الشهر أو 3 شهور أو السنة'; end if;
  metrics := public.staff_dept_metrics(v_dept);
  select id into per from clinic_people.people where admin_id = me;
  m1 := (m0 + interval '1 month' - interval '1 day')::date;
  -- this month's days (proration + «المفروض النهارده»)
  select count(*) filter (where s.status = 'work'), count(*) filter (where s.status in ('work', 'absent', 'leave', 'mission', 'quiet')),
         count(*) filter (where s.status = 'leave'), count(*) filter (where s.status = 'absent'), count(*) filter (where s.status = 'quiet'),
         count(*) filter (where s.status = 'work' and s.day <= least(today, m1))
    into n_work, n_sched, n_leave, n_abs, n_quiet, n_elapsed
    from public.staff_status_range(m0, m1) s where s.person_id = per;
  factor := case when coalesce(n_sched, 0) > 0 then n_work::numeric / n_sched else 1 end;
  f := case p_period when 'quarter' then q0 when 'year' then date_trunc('year', ref)::date else m0 end;
  t := case p_period when 'quarter' then (q0 + interval '3 months' - interval '1 day')::date
                     when 'year' then (date_trunc('year', ref) + interval '1 year' - interval '1 day')::date else m1 end;
  select incentive_basis into basis from public.staff_commitment_settings where id;
  foreach metric in array metrics loop
    tgt := null; v_exp := null; mm := f;
    tgt_m := public.staff_target_for(metric, m0, me, v_dept);
    while mm <= t loop
      if public.staff_target_for(metric, mm, me, v_dept) is not null then
        tgt := coalesce(tgt, 0) + round(public.staff_target_for(metric, mm, me, v_dept)
               * case when mm = m0 then factor when mm < m0 and per is not null then public.staff_person_factor(per, mm) else 1 end, 2);
        -- expected by today: whole earlier months + this month's share of its work days so far
        if mm < m0 then v_exp := coalesce(v_exp, 0) + round(public.staff_target_for(metric, mm, me, v_dept)
               * case when per is not null then public.staff_person_factor(per, mm) else 1 end, 2);
        elsif mm = m0 and coalesce(n_work, 0) > 0 then v_exp := coalesce(v_exp, 0) + round(tgt_m * factor * n_elapsed / n_work, 2);
        end if;
      end if;
      mm := (mm + interval '1 month')::date;
    end loop;
    act := public.staff_metric_actual(metric, f, least(t, today), me);
    ach := case when tgt > 0 then round(100 * act / tgt, 1) end;
    if basis = 'both' or (basis = 'count' and metric = metrics[1]) or (basis = 'amount' and metric = metrics[2]) then
      ach_min := case when ach is null then ach_min when ach_min is null then ach else least(ach_min, ach) end;
    end if;
    out_metrics := out_metrics || jsonb_build_object('metric', metric, 'label', public.report_metric_meta(metric)->>'label',
      'unit', public.report_metric_meta(metric)->>'unit', 'actual', act, 'target', tgt, 'expected', round(v_exp, case when metric = metrics[1] then 0 else 2 end),
      'state', case when tgt is null or v_exp is null then 'no_target' when act >= round(v_exp) then 'on_track' else 'late' end,
      'gap', case when v_exp is not null and act < round(v_exp) then round(v_exp) - act else 0 end, 'achievement', ach);
  end loop;
  return jsonb_build_object('period', coalesce(p_period, 'month'), 'from', f, 'to', t, 'month', m0, 'dept', v_dept,
    'dept_label', public.staff_dept_label(v_dept), 'name', (select name from public.admins where id = me),
    'days', jsonb_build_object('work', coalesce(n_work, 0), 'scheduled', coalesce(n_sched, 0), 'leave', coalesce(n_leave, 0), 'absent', coalesce(n_abs, 0),
                               'quiet', coalesce(n_quiet, 0), 'elapsed', coalesce(n_elapsed, 0)),
    'metrics', out_metrics, 'achievement', ach_min, 'incentive_basis', basis,
    'incentives', coalesce((select jsonb_agg(jsonb_build_object('tier', i.tier, 'amount', i.amount, 'reached', ach_min is not null and ach_min >= i.tier) order by i.tier)
                  from public.staff_target_incentives i where i.dept = v_dept and i.status = 'approved'), '[]'::jsonb),
    'commitment', jsonb_build_object('enabled', v_dept = any ((select s.enabled_depts from public.staff_commitment_settings s where s.id)::text[]),
      'quarter_start', q0,
      'events', coalesce((select jsonb_agg(jsonb_build_object('from', e.from_day, 'to', e.to_day, 'occurrence', e.occurrence, 'action', e.action,
                  'days', e.days, 'status', e.status) order by e.from_day)
                  from public.staff_commitment_events e where e.admin_id = me and e.quarter_start = q0 and e.status <> 'cancelled'), '[]'::jsonb)));
end $$;

-- 6) the owner / general manager / HR board
create function public.staff_targets_board(p_month date default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); today date := clinic_reception.business_day(now());
        m0 date := date_trunc('month', coalesce(p_month, clinic_reception.business_day(now())))::date; m1 date; v jsonb;
begin
  if me is null or not public.staff_targets_can_manage() then
    raise exception 'شاشة التارجت والالتزام للمالك والمدير العام والسوبر أدمن والموارد البشرية' using errcode = '42501'; end if;
  m1 := (m0 + interval '1 month' - interval '1 day')::date;
  with sd as materialized (select * from public.staff_status_range(m0, m1)),
  ppl as (select * from public.staff_commit_people()),
  dd as (select p.person_id, count(*) filter (where s.status = 'work') work, count(*) filter (where s.status in ('work', 'absent', 'leave', 'mission', 'quiet')) sched,
                count(*) filter (where s.status = 'leave') lv
           from ppl p left join sd s on s.person_id = p.person_id group by p.person_id),
  rw as (
    select p.person_id, p.admin_id, p.name, p.dept, dd.work, dd.sched, dd.lv,
           case when dd.sched > 0 then dd.work::numeric / dd.sched else 1 end factor,
           (public.staff_dept_metrics(p.dept))[1] m_count, (public.staff_dept_metrics(p.dept))[2] m_amount
      from ppl p join dd on dd.person_id = p.person_id),
  x as (
    select r.*, public.staff_metric_actual(r.m_count, m0, least(m1, today), r.admin_id) a_count,
           round(public.staff_target_for(r.m_count, m0, r.admin_id, r.dept) * r.factor, 0) t_count,
           public.staff_metric_actual(r.m_amount, m0, least(m1, today), r.admin_id) a_amount,
           round(public.staff_target_for(r.m_amount, m0, r.admin_id, r.dept) * r.factor, 2) t_amount
      from rw r)
  select jsonb_build_object(
    'month', m0, 'is_approver', public.report_target_is_approver(),
    'can_settings', public.report_target_is_approver() or public.has_role('super_admin') or public.has_role('general_manager'),
    'can_propose', public.report_target_can_propose(),
    'settings', (select to_jsonb(s) - 'id' - 'updated_by' || jsonb_build_object('updated_by', (select name from public.admins where id = s.updated_by))
                   from public.staff_commitment_settings s where s.id),
    'depts', (select jsonb_agg(jsonb_build_object('dept', d, 'label', public.staff_dept_label(d),
        'metrics', (select jsonb_agg(jsonb_build_object('metric', m, 'label', public.report_metric_meta(m)->>'label', 'unit', public.report_metric_meta(m)->>'unit',
            'month', public.staff_target_for(m, m0, null, case when d = 'center' then null else d end),
            'quarter', (select sum(public.staff_target_for(m, g::date, null, case when d = 'center' then null else d end))
                          from generate_series(date_trunc('quarter', m0), date_trunc('quarter', m0) + interval '2 months', interval '1 month') g),
            'year', (select sum(public.staff_target_for(m, g::date, null, case when d = 'center' then null else d end))
                       from generate_series(date_trunc('year', m0), date_trunc('year', m0) + interval '11 months', interval '1 month') g),
            'pending', (select jsonb_agg(jsonb_build_object('id', t.id, 'target', t.target, 'by', (select name from public.admins where id = t.proposed_by),
                          'mine', t.proposed_by = me))
                          from public.report_targets t where t.metric = m and t.month = m0 and t.status = 'pending' and t.admin_id is null
                            and coalesce(t.role, '') = case when d = 'center' then '' else d end))
            ) from unnest(public.staff_dept_metrics(d)) m),
        'incentives', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'tier', i.tier, 'amount', i.amount, 'status', i.status,
                          'by', (select name from public.admins where id = i.proposed_by)) order by i.tier, i.status), '[]'::jsonb)
                         from public.staff_target_incentives i where i.dept = d and i.status <> 'rejected'))
        ) from unnest(array['reception', 'nursing', 'customer_service', 'center']) d),
    'people', coalesce((select jsonb_agg(jsonb_build_object('admin_id', x.admin_id, 'name', x.name, 'dept', x.dept, 'dept_label', public.staff_dept_label(x.dept),
        'work', x.work, 'scheduled', x.sched, 'leave', x.lv, 'count', x.a_count, 'count_target', x.t_count, 'amount', x.a_amount, 'amount_target', x.t_amount,
        'achievement', case when x.t_count > 0 or x.t_amount > 0 then round(100 * least(coalesce(x.a_count / nullif(x.t_count, 0), 99), coalesce(x.a_amount / nullif(x.t_amount, 0), 99)), 1) end)
        order by x.dept, x.name) from x), '[]'::jsonb),
    'queue', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'name', coalesce(a.name, '—'), 'dept', e.dept, 'dept_label', public.staff_dept_label(e.dept),
        'from', e.from_day, 'to', e.to_day, 'work_days', e.work_days, 'occurrence', e.occurrence, 'kind', e.kind, 'action', e.action, 'days', e.days,
        'status', e.status, 'amount_preview', case when e.action = 'deduction' then e.days * public.staff_day_deduction_value(e.person_id, e.to_day) end,
        'month_days', (select coalesce(sum(o.days), 0) from public.staff_commitment_events o where o.person_id = e.person_id and o.status = 'approved'
                         and date_trunc('month', o.to_day) = date_trunc('month', e.to_day)))
        order by e.to_day, a.name)
        from public.staff_commitment_events e left join public.admins a on a.id = e.admin_id where e.status in ('pending', 'proposed')), '[]'::jsonb),
    'history', coalesce((select jsonb_agg(h order by h->>'decided_at' desc) from (select jsonb_build_object('id', e.id, 'name', a.name, 'dept_label', public.staff_dept_label(e.dept),
        'from', e.from_day, 'to', e.to_day, 'action', e.action, 'days', e.days, 'status', e.status, 'amount', e.amount, 'note', e.decision_note,
        'decided_by', (select name from public.admins where id = e.decided_by), 'decided_at', e.decided_at, 'over_cap', e.over_cap) h
        from public.staff_commitment_events e left join public.admins a on a.id = e.admin_id
       where e.status in ('notified', 'approved', 'rejected') and e.updated_at > now() - interval '120 days' order by e.decided_at desc nulls last limit 60) z), '[]'::jsonb))
    into v;
  return v;
end $$;

-- 7) decisions: notify (verbal warning told) / approve / reject a proposed deduction
create function public.staff_commitment_decide(p_event uuid, p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); e public.staff_commitment_events%rowtype; note text := btrim(coalesce(p_payload->>'note', ''));
        val numeric; cap numeric; used numeric; adj uuid; over boolean := false;
begin
  if me is null or not public.staff_targets_can_manage() then
    raise exception 'القرار للمالك والمدير العام والسوبر أدمن والموارد البشرية بس' using errcode = '42501'; end if;
  select * into e from public.staff_commitment_events where id = p_event for update;
  if e.id is null then raise exception 'الحالة دي مش موجودة'; end if;
  if e.admin_id = me then raise exception 'مينفعش تقرر في حالة بتاعتك' using errcode = '42501'; end if;
  if p_action = 'notify' then
    if e.action <> 'verbal_warning' or e.status <> 'pending' then raise exception 'التنبيه ده اتسجّل قبل كده'; end if;
    update public.staff_commitment_events set status = 'notified', decided_by = me, decided_at = now(), decision_note = nullif(note, ''), updated_at = now()
     where id = e.id;
  elsif p_action = 'reject' then
    if e.action <> 'deduction' or e.status <> 'proposed' then raise exception 'الخصم ده مش مستني قرار'; end if;
    if length(note) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    update public.staff_commitment_events set status = 'rejected', decided_by = me, decided_at = now(), decision_note = note, updated_at = now() where id = e.id;
  elsif p_action = 'approve' then
    if e.action <> 'deduction' or e.status <> 'proposed' then raise exception 'الخصم ده مش مستني قرار'; end if;
    val := public.staff_day_deduction_value(e.person_id, e.to_day);
    if coalesce(val, 0) <= 0 then
      raise exception 'الموظف مالوش قيمة يوم غياب في قاعدة الأجر — حددها من الموارد البشرية الأول'; end if;
    select deduction_cap_days into cap from public.staff_commitment_settings where id;
    select coalesce(sum(o.days), 0) into used from public.staff_commitment_events o
     where o.person_id = e.person_id and o.status = 'approved' and date_trunc('month', o.to_day) = date_trunc('month', e.to_day);
    if cap is not null and used + e.days > cap then
      over := true;
      if coalesce((p_payload->>'confirm_over_cap')::boolean, false) is not true then
        raise exception 'CAP: الخصم ده هيعدّي سقف الخصم في الشهر (% يوم من %). لو متأكد أكّد تاني.', used + e.days, cap; end if;
    end if;
    insert into clinic_people.pay_adjustments(person_id, month, kind, amount, reference, note, status, created_by)
    values (e.person_id, date_trunc('month', e.to_day)::date, 'deduction', round(e.days * val, 2), 'COMMIT-' || e.id,
            'خصم الالتزام: ' || e.work_days || ' أيام شغل من غير حالات (' || to_char(e.from_day, 'YYYY-MM-DD') || ' لـ ' || to_char(e.to_day, 'YYYY-MM-DD')
            || ') — ' || case when e.days = 2 then 'أسبوع كامل = يومين' else 'يوم' end || coalesce(' — ' || nullif(note, ''), ''), 'pending', me)
    returning id into adj;
    update public.staff_commitment_events set status = 'approved', decided_by = me, decided_at = now(), decision_note = nullif(note, ''),
           amount = round(e.days * val, 2), over_cap = over, pay_adjustment_id = adj, updated_at = now() where id = e.id;
  else raise exception 'إجراء غير معروف';
  end if;
  insert into public.report_access_audit(report_code, actor, before, after)
  values ('staff_commitment', me, jsonb_build_object('id', e.id, 'status', e.status), jsonb_build_object('action', p_action, 'note', note, 'over_cap', over));
  return (select jsonb_build_object('id', x.id, 'status', x.status, 'amount', x.amount, 'over_cap', x.over_cap, 'pay_adjustment_id', x.pay_adjustment_id)
            from public.staff_commitment_events x where x.id = e.id);
end $$;

-- 8) settings + incentives (owner's numbers only)
create function public.staff_targets_admin(p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); appr boolean := public.report_target_is_approver(); before jsonb; why text := btrim(coalesce(p_payload->>'reason', ''));
        v_dept text := p_payload->>'dept'; v_tier int; v_amount numeric; v_row public.staff_target_incentives%rowtype;
begin
  if me is null then raise exception 'سجّل دخولك الأول' using errcode = '42501'; end if;
  if p_action = 'settings' then
    if not (appr or public.has_role('super_admin') or public.has_role('general_manager')) then
      raise exception 'إعدادات الالتزام للمالك والمدير العام والسوبر أدمن بس' using errcode = '42501'; end if;
    if length(why) < 3 then raise exception 'اكتب سبب التعديل'; end if;
    select to_jsonb(s) into before from public.staff_commitment_settings s where s.id;
    update public.staff_commitment_settings set
      quiet_day_visits = case when p_payload ? 'quiet_day_visits' then nullif(p_payload->>'quiet_day_visits', '')::int else quiet_day_visits end,
      deduction_cap_days = case when p_payload ? 'deduction_cap_days' then nullif(p_payload->>'deduction_cap_days', '')::numeric else deduction_cap_days end,
      week_calendar_days = coalesce(nullif(p_payload->>'week_calendar_days', '')::int, week_calendar_days),
      start_day = coalesce(nullif(p_payload->>'start_day', '')::date, start_day),
      enabled_depts = case when p_payload ? 'enabled_depts' then array(select jsonb_array_elements_text(p_payload->'enabled_depts')) else enabled_depts end,
      incentive_basis = coalesce(nullif(p_payload->>'incentive_basis', ''), incentive_basis),
      updated_by = me, updated_at = now(), reason = why
     where id;
    insert into public.report_access_audit(report_code, actor, before, after) values ('staff_commitment_settings', me, before, p_payload);
  elsif p_action = 'incentive_set' then
    if not public.report_target_can_propose() then raise exception 'مالكش صلاحية على الحافز' using errcode = '42501'; end if;
    v_tier := (p_payload->>'tier')::int; v_amount := (p_payload->>'amount')::numeric;
    if v_dept not in ('reception', 'nursing', 'customer_service', 'center') or v_tier not in (100, 110, 120) then raise exception 'اختار القسم والمستوى'; end if;
    if v_amount is null or v_amount < 0 then raise exception 'المبلغ لازم رقم موجب'; end if;
    select to_jsonb(i) into before from public.staff_target_incentives i where i.dept = v_dept and i.tier = v_tier and i.status <> 'rejected';
    if before is not null then
      update public.staff_target_incentives set status = 'rejected', note = left(note || ' (اتستبدل)', 300) where id = (before->>'id')::uuid;
    end if;
    insert into public.staff_target_incentives(dept, tier, amount, note, status, proposed_by, approved_by, approved_at)
    values (v_dept, v_tier, v_amount, coalesce(p_payload->>'note', ''), case when appr then 'approved' else 'pending' end, me,
            case when appr then me end, case when appr then now() end);
    insert into public.report_access_audit(report_code, actor, before, after) values ('staff_incentives', me, coalesce(before, '{}'::jsonb), p_payload);
  elsif p_action in ('incentive_approve', 'incentive_reject') then
    if not appr then raise exception 'الموافقة على الحافز للمالك بس' using errcode = '42501'; end if;
    update public.staff_target_incentives set status = case when p_action = 'incentive_approve' then 'approved' else 'rejected' end,
           approved_by = me, approved_at = now() where id = (p_payload->>'id')::uuid and status = 'pending' returning * into v_row;
    if not found then raise exception 'الحافز ده مش مستني موافقة'; end if;
    insert into public.report_access_audit(report_code, actor, before, after) values ('staff_incentives', me, jsonb_build_object('id', v_row.id), jsonb_build_object('status', v_row.status));
  else raise exception 'إجراء غير معروف';
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- 9) anchored additions to the reports center (meta, actual, the metric list of report_targets_admin)
create function pg_temp.st_patch(p_fn regprocedure, p_pairs text[]) returns void language plpgsql as $p$
declare def text := pg_get_functiondef(p_fn); i int; n int;
begin
  for i in 1 .. array_length(p_pairs, 1) / 2 loop
    n := (length(def) - length(replace(def, p_pairs[2*i-1], ''))) / length(p_pairs[2*i-1]);
    if n <> 1 then raise exception 'مقطع % من % موجود % مرة (المتوقع مرة واحدة)؛ الدالة اتغيرت على السيرفر', i, p_fn, n; end if;
    def := replace(def, p_pairs[2*i-1], p_pairs[2*i]);
  end loop;
  execute def;
end $p$;

select pg_temp.st_patch('public.report_metric_meta(text)', array[
  $a$    when 'campaign_cost_per_booking' then '{"label":"تكلفة الحجز للحملة","unit":"money","lower_better":true,"scope":"campaign"}'$a$,
  $a$    when 'campaign_cost_per_booking' then '{"label":"تكلفة الحجز للحملة","unit":"money","lower_better":true,"scope":"campaign"}'
    when 'reception_arrivals' then '{"label":"تسجيل وصول مرضى","unit":"count","lower_better":false,"scope":"person"}'
    when 'reception_collected' then '{"label":"مبلغ التحصيل","unit":"money","lower_better":false,"scope":"person"}'
    when 'nursing_services' then '{"label":"خدمات منفّذة","unit":"count","lower_better":false,"scope":"person"}'
    when 'nursing_revenue' then '{"label":"إيراد الخدمات المنفّذة","unit":"money","lower_better":false,"scope":"person"}'
    when 'cs_lead_attempts' then '{"label":"محاولات تواصل مع ليدز","unit":"count","lower_better":false,"scope":"person"}'
    when 'cs_revenue' then '{"label":"تحصيل حجوزات الليدز","unit":"money","lower_better":false,"scope":"person"}'$a$]);

-- a role target of these metrics is per employee → the role's actual is the average per active employee of the role
select pg_temp.st_patch('public.report_metric_actual(text,date,uuid,uuid,text,text)', array[
  $a$  if p_metric = 'branch_revenue' then$a$,
  $a$  if p_metric in ('reception_arrivals', 'reception_collected', 'nursing_services', 'nursing_revenue', 'cs_lead_attempts', 'cs_revenue') then
    if p_admin is not null then return public.staff_metric_actual(p_metric, f, t, p_admin); end if;
    select round(avg(public.staff_metric_actual(p_metric, f, t, ad.id)), 2) into v from public.admins ad
     where ad.active and (p_role is null or ad.role = p_role or exists (select 1 from public.admin_extra_roles r where r.admin_id = ad.id and r.role = p_role))
       and public.staff_target_dept(ad.id) = coalesce(p_role, public.staff_target_dept(ad.id));
    return v;
  end if;
  if p_metric = 'branch_revenue' then$a$]);

select pg_temp.st_patch('public.report_targets_admin(text,jsonb)', array[
  $a$'lead_first_response_minutes', 'campaign_cost_per_booking']) m)$a$,
  $a$'lead_first_response_minutes', 'campaign_cost_per_booking', 'reception_arrivals', 'reception_collected', 'nursing_services', 'nursing_revenue',
                 'cs_lead_attempts', 'cs_revenue']) m)$a$]);

-- 10) grants
revoke all on function public.staff_target_dept(uuid), public.staff_targets_can_manage(), public.staff_bd_lo(date), public.staff_day_counts(date, date),
  public.staff_metric_actual(text, date, date, uuid), public.staff_eval_day(date), public.staff_status_range(date, date),
  public.staff_target_for(text, date, uuid, text), public.staff_dept_metrics(text), public.staff_dept_label(text),
  public.staff_day_deduction_value(uuid, date), public.staff_commit_people(), public.staff_commitment_scan(date, boolean),
  public.staff_person_factor(uuid, date)
  from public, anon, authenticated;
revoke all on function public.staff_targets_my(text, date), public.staff_targets_board(date), public.staff_commitment_decide(uuid, text, jsonb),
  public.staff_targets_admin(text, jsonb) from public, anon;
grant execute on function public.staff_targets_my(text, date), public.staff_targets_board(date), public.staff_commitment_decide(uuid, text, jsonb),
  public.staff_targets_admin(text, jsonb) to authenticated;

-- 11) nightly cron (04:20 Cairo in winter = 02:20 UTC; after the 04:00 business-day cutoff)
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.schedule('staff-commitment-daily', '20 2 * * *', 'select public.staff_commitment_scan()');
  end if;
end $$;

-- ===== end of migration body =====
insert into _r(step, ok, detail) values ('0 migration body applied', to_regclass('public.staff_commitment_events') is not null, null);

-- run one RPC as a real admin; returns the jsonb text or 'ERR: <message>'
create function pg_temp.as_call(p_admin uuid, p_sql text) returns text language plpgsql as $f$
declare r text; u uuid := (select a.user_id from public.admins a where a.id = p_admin);
begin
  if p_admin is null or u is null then return 'ERR: no such account (with a login) on live'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  begin
    execute 'set local role authenticated';
    execute p_sql into r;
    execute 'reset role';
    return coalesce(r, 'null');
  exception when others then
    execute 'reset role';
    return 'ERR: ' || sqlerrm;
  end;
end $f$;

create table public._st_people(k text primary key, admin_id uuid, person_id uuid);
do $p$ begin
  -- every account has a login (admins.user_id); main role OR extra role (admin_extra_roles)
  insert into public._st_people values
    ('owner', (select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and user_id is not null), null),
    ('gm', (select a.id from public.admins a where a.active and a.user_id is not null and a.id <> 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'
             and (a.role = 'general_manager' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'general_manager'))
             and not exists (select 1 from public.report_target_approvers x where x.admin_id = a.id)
           order by (a.role = 'general_manager') desc, a.name limit 1), null),
    ('super', (select a.id from public.admins a where a.active and a.user_id is not null and a.id <> 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'
             and (a.role = 'super_admin' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'super_admin'))
             and not exists (select 1 from public.report_target_approvers x where x.admin_id = a.id)
           order by (a.role = 'super_admin') desc, a.name limit 1), null),
    ('hr', (select a.id from public.admins a where a.active and a.user_id is not null and a.has_hr_access
             and a.role not in ('super_admin', 'general_manager')
             and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'general_manager'))
           order by a.name limit 1), null),
    ('other', (select a.id from public.admins a where a.active and a.user_id is not null and not a.has_hr_access and public.staff_target_dept(a.id) is null
                and a.role not in ('super_admin', 'general_manager', 'financial_manager')
                and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('super_admin', 'general_manager', 'financial_manager'))
                and not exists (select 1 from public.report_target_approvers x where x.admin_id = a.id)
                and not exists (select 1 from public.report_target_editors x where x.admin_id = a.id) order by a.name limit 1), null);
  -- one real employee per department (main or extra role), with a login, without manager / HR rights; an HR person record preferred
  insert into public._st_people
  select d, x.id, x.person_id from unnest(array['reception', 'nursing', 'customer_service']) d
   cross join lateral (select a.id, pp.id person_id from public.admins a left join clinic_people.people pp on pp.admin_id = a.id and pp.status <> 'ended' and pp.kind <> 'doctor'
                        where a.active and a.user_id is not null and public.staff_target_dept(a.id) = d and not a.has_hr_access
                          and a.role not in ('super_admin', 'general_manager', 'financial_manager')
                          and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'general_manager', 'financial_manager'))
                          and not exists (select 1 from public.report_target_approvers x where x.admin_id = a.id)
                        order by (pp.id is not null) desc, (a.role = d) desc, a.name limit 1) x;
end $p$;
insert into _r(step, ok, detail) select '0 real accounts found (login + role)', count(*) filter (where admin_id is not null and k in ('owner', 'gm', 'reception', 'nursing', 'customer_service')) = 5,
  string_agg(k || '=' || coalesce(left(admin_id::text, 8), 'none') || case when k in ('reception', 'nursing', 'customer_service') then '/person=' || coalesce(left(person_id::text, 8), 'none') else '' end, ' ') from public._st_people;
insert into _r(step, ok, detail) select '0 the 3 employees have an HR person record (needed for days)', count(person_id) = 3,
  string_agg(k || '=' || coalesce(left(person_id::text, 8), 'none'), ' ') from public._st_people where k in ('reception', 'nursing', 'customer_service');

create function pg_temp.who(p_k text) returns uuid language sql as $f$ select admin_id from public._st_people where k = p_k $f$;
create function pg_temp.pid(p_k text) returns uuid language sql as $f$ select person_id from public._st_people where k = p_k $f$;

-- 0) the REAL scan + real screens
do $t$ declare r text; begin
  begin r := public.staff_commitment_scan()::text; exception when others then r := 'ERR: ' || sqlerrm; end;
  insert into _r(step, ok, detail) values ('0 real nightly scan on the current quarter', r not like 'ERR%', r);
  begin r := public.staff_commitment_scan(clinic_reception.business_day(now()) - 1, true)::text; exception when others then r := 'ERR: ' || sqlerrm; end;
  if clinic_reception.business_day(now()) <= '2026-12-06' then
    insert into _r(step, ok, detail) values ('0 nothing counted before the start day 2026-12-06', r like '%قبل يوم البدء%' and not exists (select 1 from public.staff_commitment_events), r);
  end if;
  -- the real day evaluation over the last 10 days (live shifts / punches / leave / closures), forced past the start day
  update public.staff_commitment_settings set start_day = clinic_reception.business_day(now()) - 10;
  begin r := public.staff_commitment_scan()::text; exception when others then r := 'ERR: ' || sqlerrm; end;
  insert into _r(step, ok, detail) values ('0 real scan of the last 10 days (live data)', r not like 'ERR%', r);
  insert into _r(step, ok, detail) values ('0 real day statuses (count only)', true, (select string_agg(status || '=' || n, ' ') from (select status, count(*) n from public.staff_commit_day_status group by 1) z));
  delete from public.staff_commitment_events;  -- keep the controlled quarter clean
  update public.staff_commitment_settings set start_day = '2026-12-06';
  insert into _r(step, ok, detail) values ('0 real events found (count only)', true, (select count(*)::text || ' events, ' || count(*) filter (where action = 'deduction') || ' deductions' from public.staff_commitment_events));
  foreach r in array array['reception', 'nursing', 'customer_service'] loop
    insert into _r(step, ok, detail) select '0 card ' || r || ' (real)', x not like 'ERR%', left(x, 200)
      from (select pg_temp.as_call(pg_temp.who(r), $$select public.staff_targets_my('month')::text$$) x) z;
    insert into _r(step, ok, detail) select '0 card ' || r || ' 3 months + year', x not like 'ERR%', left(x, 120)
      from (select pg_temp.as_call(pg_temp.who(r), $$select (public.staff_targets_my('quarter')->>'to') || ' / ' || (public.staff_targets_my('year')->>'to')$$) x) z;
  end loop;
  foreach r in array array['gm', 'super', 'owner', 'hr'] loop
    insert into _r(step, ok, detail) select '0 board ' || r, x not like 'ERR%', left(x, 160)
      from (select pg_temp.as_call(pg_temp.who(r), $$select jsonb_build_object('people', jsonb_array_length(b->'people'), 'queue', jsonb_array_length(b->'queue'))::text from public.staff_targets_board() b$$) x) z;
  end loop;
end $t$;

-- 1) refusals
do $t$ declare r text; x text; begin
  foreach r in array array['reception', 'nursing', 'customer_service', 'other'] loop
    x := pg_temp.as_call(pg_temp.who(r), $$select public.staff_targets_board()::text$$);
    insert into _r(step, ok, detail) values ('1 board refused for ' || r, x like 'ERR%', x);
    x := pg_temp.as_call(pg_temp.who(r), $$select public.staff_commitment_decide(gen_random_uuid(), 'approve')::text$$);
    insert into _r(step, ok, detail) values ('1 decision refused for ' || r, x like 'ERR: القرار%', x);
    x := pg_temp.as_call(pg_temp.who(r), $$select public.staff_targets_admin('settings', '{"reason":"تجربة","deduction_cap_days":5}')::text$$);
    insert into _r(step, ok, detail) values ('1 settings refused for ' || r, x like 'ERR%', x);
  end loop;
  x := pg_temp.as_call(pg_temp.who('other'), $$select public.staff_targets_my()::text$$);
  insert into _r(step, ok, detail) values ('1 card refused for a role without a department', x like 'ERR%', x);
end $t$;

-- 2) controlled quarter: day cache + «حالات» from a test table
create table public._st_test_counts(admin_id uuid, dept text, day date, n bigint);
update public.staff_commitment_settings set start_day = '2026-01-01';  -- the controlled quarter is before the real start day
create or replace function public.staff_day_counts(p_from date, p_to date) returns table(admin_id uuid, dept text, day date, n bigint)
language sql stable security definer set search_path = pg_catalog, public as $f$
  select c.admin_id, c.dept, c.day, c.n from public._st_test_counts c where c.day between p_from and p_to
$f$;
do $t$ declare d date; k text; z date[]; begin
  for d in select g::date from generate_series('2026-01-01'::date, '2026-04-30'::date, interval '1 day') g loop
    insert into public.staff_commit_days(day) values (d) on conflict do nothing;
    foreach k in array array['reception', 'nursing', 'customer_service'] loop
      if pg_temp.pid(k) is null or extract(dow from d) = 5 then continue; end if;  -- Friday = no shift
      insert into public.staff_commit_day_status(day, person_id, status)
      values (d, pg_temp.pid(k), case when k = 'nursing' and d = '2026-01-07' then 'leave' else 'work' end) on conflict do nothing;
      z := case k when 'reception' then array['2026-01-05','2026-01-06','2026-01-07','2026-01-12','2026-01-13','2026-01-14','2026-01-19','2026-01-20','2026-01-21',
                                              '2026-01-24','2026-01-25','2026-01-26','2026-01-27','2026-01-28','2026-01-29','2026-01-31']::date[]
                  when 'nursing' then array['2026-01-05','2026-01-06','2026-01-07']::date[]
                  else array['2026-01-05','2026-01-06','2026-01-07','2026-01-12','2026-01-13','2026-01-14','2026-01-19','2026-01-20','2026-01-21',
                             '2026-04-06','2026-04-07','2026-04-08']::date[] end;
      if not d = any (z) then insert into public._st_test_counts values (pg_temp.who(k), k, d, 4); end if;
    end loop;
  end loop;
end $t$;
do $t$ declare r text; begin
  begin r := public.staff_commitment_scan('2026-03-31', false)::text; exception when others then r := 'ERR: ' || sqlerrm; end;
  insert into _r(step, ok, detail) values ('2 scan Q1 2026 (test days)', r not like 'ERR%', r);
  begin r := public.staff_commitment_scan('2026-04-30', false)::text; exception when others then r := 'ERR: ' || sqlerrm; end;
  insert into _r(step, ok, detail) values ('2 scan Q2 2026 (test days)', r not like 'ERR%', r);
  begin r := public.staff_commitment_scan('2026-03-31', false)::text; exception when others then r := 'ERR: ' || sqlerrm; end;
  insert into _r(step, ok, detail) values ('2 scan Q1 again = idempotent', r like '%"created": 0%' and r like '%"upgraded": 0%' and r like '%"cancelled": 0%', r);
end $t$;
insert into _r(step, ok, detail)
select '2 reception: warning 1, warning 2, deduction 1 day, week = 2 days', coalesce(string_agg(e.action || ':' || e.days || ':' || e.status, ' | ' order by e.from_day)
       = 'verbal_warning:0.0:pending | verbal_warning:0.0:pending | deduction:1.0:proposed | deduction:2.0:proposed', false),
       'person=' || coalesce(left(pg_temp.pid('reception')::text, 8), 'none') || ' ' || string_agg(e.from_day || '→' || e.to_day || ' #' || e.occurrence || ' ' || e.action || ' ' || e.days, ' | ' order by e.from_day)
  from public.staff_commitment_events e where e.admin_id = pg_temp.who('reception') and e.quarter_start = '2026-01-01';
insert into _r(step, ok, detail)
select '2 nursing: approved leave day is skipped → no event', count(*) = 0 and pg_temp.pid('nursing') is not null, count(*)::text || ' events, person=' || coalesce(left(pg_temp.pid('nursing')::text, 8), 'none')
  from public.staff_commitment_events e where e.admin_id = pg_temp.who('nursing') and e.quarter_start = '2026-01-01';
insert into _r(step, ok, detail)
select '2 customer service: Q1 = 2 warnings + deduction; Q2 starts again at warning 1',
       coalesce(string_agg(e.quarter_start || ' #' || e.occurrence || ' ' || e.action, ' | ' order by e.from_day)
       = '2026-01-01 #1 verbal_warning | 2026-01-01 #2 verbal_warning | 2026-01-01 #3 deduction | 2026-04-01 #1 verbal_warning', false),
       coalesce('person=' || left(pg_temp.pid('customer_service')::text, 8) || ' ', 'no HR person record ') || string_agg(e.quarter_start || ' #' || e.occurrence || ' ' || e.action, ' | ' order by e.from_day)
  from public.staff_commitment_events e where e.admin_id = pg_temp.who('customer_service') and e.quarter_start in ('2026-01-01', '2026-04-01');

-- 3) decisions
create function pg_temp.ev(p_k text, p_occ int, p_q date default '2026-01-01') returns uuid language sql as $f$
  select id from public.staff_commitment_events where admin_id = pg_temp.who(p_k) and occurrence = p_occ and quarter_start = p_q and kind = 'streak' $f$;
do $t$ declare x text; hr uuid := coalesce(pg_temp.who('hr'), pg_temp.who('owner')); begin
  x := pg_temp.as_call(pg_temp.who('reception'), format($$select public.staff_commitment_decide(%L, 'notify')::text$$, pg_temp.ev('reception', 1)));
  insert into _r(step, ok, detail) values ('3 reception cannot record his own warning', x like 'ERR%', x);
  x := pg_temp.as_call(hr, format($$select public.staff_commitment_decide(%L, 'notify')::text$$, pg_temp.ev('reception', 1)));
  insert into _r(step, ok, detail) values ('3 «اتبلّغ» by HR (or owner) → notified', x like '%"notified"%', x);
  x := pg_temp.as_call(hr, format($$select public.staff_commitment_decide(%L, 'notify')::text$$, pg_temp.ev('reception', 1)));
  insert into _r(step, ok, detail) values ('3 «اتبلّغ» twice refused', x like 'ERR%', x);
  if public.staff_day_deduction_value(pg_temp.pid('reception'), '2026-01-21') is null then
    x := pg_temp.as_call(pg_temp.who('gm'), format($$select public.staff_commitment_decide(%L, 'approve')::text$$, pg_temp.ev('reception', 3)));
    insert into _r(step, ok, detail) values ('3 approve without a pay rule → refused (HR message)', x like '%قاعدة الأجر%', x);
    insert into clinic_people.pay_rules(person_id, valid_from, valid_to, absence_day, note, status, created_by)
    values (pg_temp.pid('reception'), '2026-01-01', '2026-01-31', 100, 'قاعدة تجربة — تتراجع', 'approved', pg_temp.who('owner'));
  end if;
  x := pg_temp.as_call(pg_temp.who('gm'), format($$select public.staff_commitment_decide(%L, 'approve')::text$$, pg_temp.ev('reception', 3)));
  insert into _r(step, ok, detail) values ('3 GM approves the 1-day deduction → pay_adjustments pending', x like '%"approved"%'
    and exists (select 1 from clinic_people.pay_adjustments where reference = 'COMMIT-' || pg_temp.ev('reception', 3) and kind = 'deduction' and status = 'pending'), x);
  x := pg_temp.as_call(pg_temp.who('owner'), $$select public.staff_targets_admin('settings', '{"reason":"سقف تجربة","deduction_cap_days":2}')::text$$);
  insert into _r(step, ok, detail) values ('3 owner sets the monthly cap (2 days)', x like '%"ok"%', x);
  x := pg_temp.as_call(coalesce(pg_temp.who('super'), pg_temp.who('owner')), format($$select public.staff_commitment_decide(%L, 'approve')::text$$, pg_temp.ev('reception', 4)));
  insert into _r(step, ok, detail) values ('3 week (2 days) over the cap → warning, not applied', x like 'ERR: CAP%', x);
  x := pg_temp.as_call(coalesce(pg_temp.who('super'), pg_temp.who('owner')), format($$select public.staff_commitment_decide(%L, 'approve', '{"confirm_over_cap":true}')::text$$, pg_temp.ev('reception', 4)));
  insert into _r(step, ok, detail) values ('3 confirmed → approved, over_cap = true, 2 × absence day', x like '%"over_cap": true%', x);
  x := pg_temp.as_call(pg_temp.who('gm'), format($$select public.staff_commitment_decide(%L, 'reject')::text$$, pg_temp.ev('customer_service', 3)));
  insert into _r(step, ok, detail) values ('3 reject without a reason → refused', x like 'ERR%', x);
  x := pg_temp.as_call(pg_temp.who('gm'), format($$select public.staff_commitment_decide(%L, 'reject', '{"note":"كان في تدريب"}')::text$$, pg_temp.ev('customer_service', 3)));
  insert into _r(step, ok, detail) values ('3 GM rejects with a reason → rejected, nothing in payroll', x like '%"rejected"%'
    and not exists (select 1 from clinic_people.pay_adjustments where reference = 'COMMIT-' || pg_temp.ev('customer_service', 3)), x);
  x := pg_temp.as_call(pg_temp.who('reception'), $$select (public.staff_targets_my('month', '2026-01-15')->'commitment')::text$$);
  insert into _r(step, ok, detail) values ('3 card shows the reception events of Q1', x like '%deduction%', left(x, 200));
end $t$;

-- 4) targets + incentives
do $t$ declare x text; m text := to_char(date_trunc('month', clinic_reception.business_day(now())), 'YYYY-MM-DD'); begin
  x := pg_temp.as_call(pg_temp.who('owner'), format($$select (public.report_targets_admin('set', '{"metric":"reception_arrivals","role":"reception","target":260,"month":"%s"}'))->>'month'$$, m));
  insert into _r(step, ok, detail) values ('4 owner sets reception arrivals target → approved', x not like 'ERR%' and exists (select 1 from public.report_targets where metric = 'reception_arrivals' and status = 'approved'), x);
  x := pg_temp.as_call(pg_temp.who('gm'), format($$select (public.report_targets_admin('set', '{"metric":"reception_collected","role":"reception","target":110000,"month":"%s"}'))->>'month'$$, m));
  insert into _r(step, ok, detail) values ('4 GM proposes collected target → pending', x not like 'ERR%' and exists (select 1 from public.report_targets where metric = 'reception_collected' and status = 'pending'), x);
  x := pg_temp.as_call(pg_temp.who('gm'), format($$select (public.report_targets_admin('approve', '{"id":"%s"}'))->>'month'$$, (select id from public.report_targets where metric = 'reception_collected' and status = 'pending')));
  insert into _r(step, ok, detail) values ('4 GM cannot approve', x like 'ERR%', x);
  x := pg_temp.as_call(pg_temp.who('owner'), format($$select (public.report_targets_admin('approve', '{"id":"%s"}'))->>'month'$$, (select id from public.report_targets where metric = 'reception_collected' and status = 'pending')));
  insert into _r(step, ok, detail) values ('4 owner approves', x not like 'ERR%', x);
  x := pg_temp.as_call(pg_temp.who('reception'), $$select (public.report_targets_admin('set', '{"metric":"reception_collected","role":"reception","target":1}'))->>'month'$$);
  insert into _r(step, ok, detail) values ('4 reception cannot propose a target', x like 'ERR%', x);
  x := pg_temp.as_call(pg_temp.who('reception'), $$select (public.staff_targets_my('month')->'metrics')::text$$);
  insert into _r(step, ok, detail) values ('4 reception card shows the approved targets (prorated)', x like '%"target": %' and x not like '%"target": null%', left(x, 220));
  x := pg_temp.as_call(pg_temp.who('owner'), $$select public.staff_targets_admin('incentive_set', '{"dept":"reception","tier":100,"amount":500}')::text$$);
  insert into _r(step, ok, detail) values ('4 owner sets incentive 100% (approved)', x like '%"ok"%' and exists (select 1 from public.staff_target_incentives where tier = 100 and status = 'approved'), x);
  x := pg_temp.as_call(pg_temp.who('gm'), $$select public.staff_targets_admin('incentive_set', '{"dept":"reception","tier":110,"amount":800}')::text$$);
  insert into _r(step, ok, detail) values ('4 GM proposes incentive 110% (pending)', x like '%"ok"%' and exists (select 1 from public.staff_target_incentives where tier = 110 and status = 'pending'), x);
  x := pg_temp.as_call(pg_temp.who('gm'), format($$select public.staff_targets_admin('incentive_approve', '{"id":"%s"}')::text$$, (select id from public.staff_target_incentives where status = 'pending')));
  insert into _r(step, ok, detail) values ('4 GM cannot approve an incentive', x like 'ERR%', x);
  x := pg_temp.as_call(pg_temp.who('nursing'), $$select (public.staff_targets_my()->'dept')::text$$);
  insert into _r(step, ok, detail) values ('4 nursing card', x = '"nursing"', x);
  x := pg_temp.as_call(pg_temp.who('customer_service'), $$select (public.staff_targets_my()->'dept')::text$$);
  insert into _r(step, ok, detail) values ('4 customer service card', x = '"customer_service"', x);
end $t$;

-- the test-only swap/table go away before the rollback body
drop function public.staff_day_counts(date, date);
drop table public._st_test_counts;
drop table public._st_people;
create function public.staff_day_counts(p_from date, p_to date) returns table(admin_id uuid, dept text, day date, n bigint)
language sql stable as $f$ select null::uuid, null::text, null::date, 0::bigint where false $f$;

-- ===== rollback body (supabase/rollbacks/20261201200000_staff_targets_commitment.rollback.sql) =====
do $$ begin
  if to_regclass('public.staff_targets_saved_defs') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    execute $q$select cron.unschedule(jobid) from cron.job where jobname = 'staff-commitment-daily'$q$;
  end if;
end $$;

do $$ declare r record; begin
  for r in select def from public.staff_targets_saved_defs where sig like 'public.%' loop execute r.def; end loop;
end $$;

delete from public.report_targets where metric in ('reception_arrivals', 'reception_collected', 'nursing_services', 'nursing_revenue', 'cs_lead_attempts', 'cs_revenue');
alter table public.report_targets drop constraint report_targets_metric_check;
do $$ begin
  execute 'alter table public.report_targets add constraint report_targets_metric_check '
    || (select def from public.staff_targets_saved_defs where sig = 'report_targets_metric_check');
end $$;

drop function public.staff_targets_admin(text, jsonb);
drop function public.staff_commitment_decide(uuid, text, jsonb);
drop function public.staff_targets_board(date);
drop function public.staff_targets_my(text, date);
drop function public.staff_person_factor(uuid, date);
drop function public.staff_commitment_scan(date, boolean);
drop function public.staff_commit_people();
drop function public.staff_day_deduction_value(uuid, date);
drop function public.staff_dept_label(text);
drop function public.staff_dept_metrics(text);
drop function public.staff_target_for(text, date, uuid, text);
drop function public.staff_status_range(date, date);
drop function public.staff_eval_day(date);
drop function public.staff_metric_actual(text, date, date, uuid);
drop function public.staff_day_counts(date, date);
drop function public.staff_bd_lo(date);
drop function public.staff_targets_can_manage();
drop function public.staff_target_dept(uuid);
drop table public.staff_commitment_events;
drop table public.staff_commit_day_status;
drop table public.staff_commit_days;
drop table public.staff_target_incentives;
drop table public.staff_commitment_settings;
drop table public.staff_targets_saved_defs;
-- ===== end of rollback body =====
insert into _r(step, ok, detail) values ('5 rollback body: new objects gone, reports functions restored',
  to_regclass('public.staff_commitment_events') is null and to_regprocedure('public.staff_targets_my(text,date)') is null
  and pg_get_functiondef('public.report_metric_meta(text)'::regprocedure) not like '%reception_arrivals%'
  and pg_get_functiondef('public.report_targets_admin(text,jsonb)'::regprocedure) not like '%reception_arrivals%', null);

insert into _r(step, ok, detail)
  select x, false, 'did not run' from unnest(array['0 migration body applied', '0 real accounts found (login + role)', '0 real nightly scan on the current quarter',
    '2 scan Q1 2026 (test days)', '2 reception: warning 1, warning 2, deduction 1 day, week = 2 days', '2 nursing: approved leave day is skipped → no event',
    '2 customer service: Q1 = 2 warnings + deduction; Q2 starts again at warning 1', '3 GM approves the 1-day deduction → pay_adjustments pending',
    '3 week (2 days) over the cap → warning, not applied', '3 confirmed → approved, over_cap = true, 2 × absence day',
    '4 owner approves', '5 rollback body: new objects gone, reports functions restored']) x
  where not exists (select 1 from _r where step = x);
select step, ok, detail from _r order by n;
rollback;
