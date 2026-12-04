-- «التارجت والالتزام» — the owner's rules of 2026-12-01 (via main chat 7), on top of 20261201200000 + 20261201210000. Owner's words:
--   «مبلغ الحافز من ٢ إلي ٥٪ من الراتب، وحافز سنوي من ٥ إلي ٧٪ من الراتب علي حساب آخر راتب شهر في السنة»
--   «اليوم الهادي معناه ان كل الموظفين مسجلين ارقام قليلة حتي لو كانت ٠، لكن لما يبقي موظف مسجل ٠ وموظف مسجل ١٠ حالات هنا تبقي مشكلة»
--   «الخصم ممكن يبقي نص يوم ويوم ويومين ثم فصل نهائي لعدم التزام الزميل»
-- 1) Incentive = a percentage of the salary, not a fixed amount.
--    Monthly: 100 / 110 / 120 % of the month's target = 2 / 3.5 / 5 % of that month's base salary.
--    Yearly (new): 100 / 110 / 120 % of the year's target = 5 / 6 / 7 % of the salary of the last month of the year.
--    Both sets of percentages are settings that only the owner (target approver) changes. Salary = the approved employment
--    contract amount covering the whole month (clinic_finance.business_requests, kind employment): the same source payroll uses
--    («base»). The card shows the percentage AND the computed amount, to its owner only.
--    Nothing is paid automatically: «الحوافز المستحقة» on the board (month / year ended) → «اعتمد الحافز» by the owner, GM,
--    super admin or HR writes clinic_people.pay_adjustments kind bonus, status pending, reference INCENT-M-<person>-<yyyy-mm> /
--    INCENT-Y-<person>-<yyyy> (unique → never twice), the existing payroll path. The fixed-amount incentive table
--    (staff_target_incentives) and its RPC actions stay (nothing deleted); the screens no longer use them.
-- 2) Quiet day = compared with colleagues, not a center-wide threshold. A zero day counts against an employee only if at least one
--    OTHER colleague of the same department who worked that day recorded ≥ peer_min_cases «حالات» (setting, default 3). Everyone
--    low or zero → the day does not count; alone in the department that day → does not count. Such a day is skipped (it neither
--    counts nor breaks the streak). For the target proration a day where everyone of the department who worked was under the
--    threshold is a quiet day (not counted). settings.quiet_day_visits stays (not deleted) but is no longer used (replaced).
-- 3) Ladder of the events inside a quarter: 1 verbal warning, 2 verbal warning, 3 half-day deduction, 4 one day, 5 two days,
--    6+ «فصل مقترح». The dismissal is NEVER executed in the system: a red alert for the owner / GM / super admin / HR only, with
--    «لازم إجراءات قانونية — راجع المستشار», recorded with «اطّلعت»; the employee's card does not show it.
--    A whole week of zero: the streak's event goes up week_extra_steps rungs (setting, default 1 — e.g. half day → one day; the
--    owner confirmed 2026-12-01 «بينطّ درجتين بدل درجة»; 0 = off). Already decided → the difference only, as a separate «week» event.
-- 4) Owner 2026-12-01 (targets file): «التنبيه والخصم علي الايام اللي فيها ٠ تسجيل عند الموظف مقارنة بزمايله في نفس الشيفت، ولو
--    الموظف في الشفت لوحده وما سجلش لا يحتسب عليه شيء» → the colleague must be in the SAME SHIFT (overlapping planned shift
--    times from the attendance plan, cached per day); when a shift time is unknown, the same day is used.
--    «عند عدم التحصيل لا يستحق مكافأة ولكن لا يخصم منه شيء» → unchanged by design: warnings / deductions count «حالات» only
--    (arrivals / services executed / lead attempts); the amount metric only feeds the incentive.
-- 5) Explicit quarter / year targets (the center's year is not ×12): report_targets.period ('month' default, 'quarter', 'year';
--    month = the period's first day). Set through the same report_targets_admin (payload period), same approval. A quarter / year
--    without its own approved target = the sum of its months (as before). Explicit targets carry forward like the months; the
--    personal one is reduced by the days not worked in the months that already passed. Month reports use period 'month' only.
-- Technique: full re-definitions of staff_targets_my / staff_person_factor / staff_commitment_scan and anchored patches of the
-- others; every previous body is saved in staff_targets_saved_defs for the rollback.
-- Rollback: supabase/rollbacks/20261201220000_staff_targets_owner_rules.rollback.sql
begin;
do $$ begin
  if to_regprocedure('public.staff_targets_my(text,date)') is null then raise exception 'طبّق التارجت والالتزام (20261201200000) أولًا'; end if;
  if not exists (select 1 from public.staff_targets_saved_defs where sig = 'amount_percent:public.staff_targets_my(text,date)') then
    raise exception 'طبّق التارجت بالنسبة (20261201210000) أولًا'; end if;
  if to_regprocedure('public.staff_targets_for_admin(uuid,text,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.business_requests') is null then raise exception 'عقود العمل (clinic_finance.business_requests) مش موجودة'; end if;
end $$;

insert into public.staff_targets_saved_defs(sig, def)
select 'owner_rules:' || s, pg_get_functiondef(s::regprocedure) from unnest(array['public.staff_targets_my(text,date)', 'public.staff_person_factor(uuid,date)',
  'public.staff_commitment_scan(date,boolean)', 'public.staff_eval_day(date)', 'public.staff_targets_board(date)',
  'public.staff_commitment_decide(uuid,text,jsonb)', 'public.staff_targets_admin(text,jsonb)', 'public.report_targets_admin(text,jsonb)',
  'public.report_targets_vs_actual(date,uuid)', 'public.staff_target_for(text,date,uuid,text)']) s;
insert into public.staff_targets_saved_defs(sig, def) values ('owner_rules:index:report_targets_uq', pg_get_indexdef('public.report_targets_uq'::regclass));
insert into public.staff_targets_saved_defs(sig, def)
select 'owner_rules:constraint:' || c.conname, pg_get_constraintdef(c.oid) from pg_constraint c
 where c.conrelid = 'public.staff_commitment_events'::regclass and c.contype = 'c' and pg_get_constraintdef(c.oid) like '%verbal_warning%';

-- settings
alter table public.staff_commitment_settings
  add column peer_min_cases integer not null default 3 check (peer_min_cases between 1 and 1000),
  add column week_extra_steps integer not null default 1 check (week_extra_steps between 0 and 3),
  add column incentive_month_pct numeric(5,2)[] not null default array[2, 3.5, 5]::numeric(5,2)[]
    check (array_length(incentive_month_pct, 1) = 3 and 0 <= all (incentive_month_pct) and 100 >= all (incentive_month_pct)),
  add column incentive_year_pct numeric(5,2)[] not null default array[5, 6, 7]::numeric(5,2)[]
    check (array_length(incentive_year_pct, 1) = 3 and 0 <= all (incentive_year_pct) and 100 >= all (incentive_year_pct));
comment on column public.staff_commitment_settings.quiet_day_visits is
  'اتستبدل (المالك 2026-12-01): اليوم الهادي بقى مقارنة بالزملاء (peer_min_cases). العمود ده مش مستخدم ومتساب من غير حذف.';

-- 4) the planned shift of each cached day (colleagues = same shift)
alter table public.staff_commit_day_status add column shift_start timestamptz, add column shift_end timestamptz;

-- 5) explicit quarter / year targets
alter table public.report_targets add column period text not null default 'month' check (period in ('month', 'quarter', 'year'));
alter table public.report_targets add constraint report_targets_period_start_check check (period = 'month'
  or (campaign_code is null and month is not null and extract(month from month)::int in (1, 4, 7, 10) and (period = 'quarter' or extract(month from month) = 1)));
drop index public.report_targets_uq;
create unique index report_targets_uq on public.report_targets(coalesce(month, '0001-01-01'::date), coalesce(branch_id::text, ''), coalesce(admin_id::text, ''),
  coalesce(role, ''), metric, coalesce(campaign_code, ''), period) where status <> 'rejected';

-- events: the new ladder (half day, dismissal)
do $$ declare c record; begin
  for c in select conname from pg_constraint where conrelid = 'public.staff_commitment_events'::regclass and contype = 'c'
            and pg_get_constraintdef(oid) like '%verbal_warning%' loop
    execute format('alter table public.staff_commitment_events drop constraint %I', c.conname);
  end loop;
end $$;
alter table public.staff_commitment_events
  add constraint staff_commitment_events_action_check check (action in ('verbal_warning', 'deduction', 'dismissal')),
  add constraint staff_commitment_events_days_action_check check ((action in ('verbal_warning', 'dismissal')) = (days = 0)),
  add constraint staff_commitment_events_status_action_check check (
    (action in ('verbal_warning', 'dismissal') and status in ('pending', 'notified', 'cancelled'))
    or (action = 'deduction' and status in ('proposed', 'approved', 'rejected', 'cancelled')));

-- helpers
create function public.staff_ladder(p_occ integer, out action text, out days numeric) language sql immutable as $$
  select case when p_occ <= 2 then 'verbal_warning' when p_occ <= 5 then 'deduction' else 'dismissal' end,
         (case p_occ when 3 then 0.5 when 4 then 1 when 5 then 2 else 0 end)::numeric
$$;

create function public.staff_month_salary(p_person uuid, p_month date) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select b.amount from clinic_finance.business_requests b join clinic_people.people p on p.finance_subject = b.subject
   where p.id = p_person and b.kind = 'employment' and b.status = 'approved'
     and date_trunc('month', p_month)::date >= (b.payload->>'from')::date
     and (date_trunc('month', p_month) + interval '1 month' - interval '1 day')::date <= (b.payload->>'to')::date
   order by b.created_at desc limit 1
$$;

-- monthly targets only (explicit quarter / year rows are read by staff_target_period_for)
create or replace function public.staff_target_for(p_metric text, p_month date, p_admin uuid, p_role text) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select t.target from public.report_targets t
   where t.metric = p_metric and t.status = 'approved' and t.period = 'month' and t.month <= p_month and t.campaign_code is null
     and ((p_admin is not null and t.admin_id = p_admin) or (p_role is not null and t.role = p_role and t.admin_id is null)
          or (p_admin is null and p_role is null and t.admin_id is null and t.role is null and t.branch_id is null))
   order by t.month desc, (t.admin_id is not null) desc
   limit 1
$$;
create function public.staff_target_period_for(p_metric text, p_period text, p_start date, p_admin uuid, p_role text) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select t.target from public.report_targets t
   where t.metric = p_metric and t.status = 'approved' and t.period = p_period and t.month <= p_start and t.campaign_code is null
     and ((p_admin is not null and t.admin_id = p_admin) or (p_role is not null and t.role = p_role and t.admin_id is null)
          or (p_admin is null and p_role is null and t.admin_id is null and t.role is null and t.branch_id is null))
   order by t.month desc, (t.admin_id is not null) desc
   limit 1
$$;

-- cached work days with the person's own «حالات» and the best colleague of the same department IN THE SAME SHIFT (null = alone)
create function public.staff_peer_days(p_from date, p_to date)
returns table(person_id uuid, admin_id uuid, dept text, day date, n bigint, peer_max bigint)
language sql stable security definer set search_path = pg_catalog, public as $$
  with ppl as (select * from public.staff_commit_people()),
  w as (select s.day, s.person_id, p.admin_id, p.dept, s.shift_start, s.shift_end from public.staff_commit_day_status s join ppl p on p.person_id = s.person_id
         where s.day between p_from and p_to and s.status = 'work'),
  c as (select x.admin_id, x.dept, x.day, sum(x.n) n from public.staff_day_counts(p_from, p_to) x group by 1, 2, 3),
  x as (select w.*, coalesce(c.n, 0)::bigint n from w left join c on c.admin_id = w.admin_id and c.dept = w.dept and c.day = w.day)
  select x.person_id, x.admin_id, x.dept, x.day, x.n,
         (select max(y.n) from x y where y.dept = x.dept and y.day = x.day and y.person_id <> x.person_id
             and (x.shift_start is null or x.shift_end is null or y.shift_start is null or y.shift_end is null
                  or tstzrange(x.shift_start, x.shift_end) && tstzrange(y.shift_start, y.shift_end)))
    from x
$$;

-- 2) no more center-wide quiet marking in the day evaluation
do $$ declare def text := pg_get_functiondef('public.staff_eval_day(date)'::regprocedure);
  a text := $a$           then case when q.quiet then 'quiet' else 'work' end$a$;
begin
  if (length(def) - length(replace(def, a, ''))) <> length(a) then raise exception 'staff_eval_day اتغيرت على السيرفر'; end if;
  execute replace(def, a, $b$           then 'work'  -- quiet = compared with colleagues (staff_peer_days), not here$b$);
end $$;

create or replace function public.staff_person_factor(p_person uuid, p_month date) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  with b as (select date_trunc('month', p_month)::date m0, (date_trunc('month', p_month) + interval '1 month' - interval '1 day')::date m1,
                    clinic_reception.business_day(now()) today),
  s as (select r.* from b, public.staff_status_range(b.m0, b.m1) r where r.person_id = p_person),
  q as (select z.day from b, public.staff_peer_days(b.m0, least(b.m1, b.today - 1)) z
         where z.person_id = p_person and greatest(z.n, coalesce(z.peer_max, 0)) < (select peer_min_cases from public.staff_commitment_settings where id))
  select case when count(*) filter (where s.status in ('work', 'absent', 'leave', 'mission', 'quiet')) > 0
              then round(count(*) filter (where s.status = 'work' and s.day not in (select day from q))::numeric
                         / count(*) filter (where s.status in ('work', 'absent', 'leave', 'mission', 'quiet')), 4)
              else 1 end
    from s
$$;

-- 1) the card, computed for any employee (internal) — the employee RPC below wraps it
create function public.staff_targets_for_admin(p_admin uuid, p_period text default 'month', p_day date default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := p_admin; v_dept text; per uuid; today date := clinic_reception.business_day(now());
        ref date := coalesce(p_day, clinic_reception.business_day(now())); m0 date := date_trunc('month', ref)::date; m1 date;
        f date; t date; mm date; n_work int; n_sched int; n_leave int; n_abs int; n_quiet int; n_elapsed int; q_days int; factor numeric; metric text;
        tgt numeric; tgt_m numeric; act numeric; v_exp numeric; out_metrics jsonb := '[]'; ach numeric; ach_min numeric := null; basis text;
        q0 date := date_trunc('quarter', ref)::date; metrics text[]; st public.staff_commitment_settings%rowtype; sal numeric; pcts numeric[];
begin
  v_dept := public.staff_target_dept(me);
  if v_dept is null then return null; end if;
  if coalesce(p_period, 'month') not in ('month', 'quarter', 'year') then raise exception 'اختار الشهر أو 3 شهور أو السنة'; end if;
  select * into st from public.staff_commitment_settings where id;
  metrics := public.staff_dept_metrics(v_dept);
  select id into per from clinic_people.people where admin_id = me;
  m1 := (m0 + interval '1 month' - interval '1 day')::date;
  select count(*) filter (where s.status = 'work'), count(*) filter (where s.status in ('work', 'absent', 'leave', 'mission', 'quiet')),
         count(*) filter (where s.status = 'leave'), count(*) filter (where s.status = 'absent'), count(*) filter (where s.status = 'quiet'),
         count(*) filter (where s.status = 'work' and s.day <= least(today, m1))
    into n_work, n_sched, n_leave, n_abs, n_quiet, n_elapsed
    from public.staff_status_range(m0, m1) s where s.person_id = per;
  -- quiet days (everyone of the department who worked was under the threshold) are not counted
  select count(*) into q_days from public.staff_peer_days(m0, least(m1, today - 1)) z
   where z.person_id = per and greatest(z.n, coalesce(z.peer_max, 0)) < st.peer_min_cases;
  n_work := coalesce(n_work, 0) - coalesce(q_days, 0); n_elapsed := coalesce(n_elapsed, 0) - coalesce(q_days, 0); n_quiet := coalesce(n_quiet, 0) + coalesce(q_days, 0);
  factor := case when coalesce(n_sched, 0) > 0 then n_work::numeric / n_sched else 1 end;
  f := case p_period when 'quarter' then q0 when 'year' then date_trunc('year', ref)::date else m0 end;
  t := case p_period when 'quarter' then (q0 + interval '3 months' - interval '1 day')::date
                     when 'year' then (date_trunc('year', ref) + interval '1 year' - interval '1 day')::date else m1 end;
  basis := st.incentive_basis;
  foreach metric in array metrics loop
    tgt := null; v_exp := null; mm := f;
    tgt_m := public.staff_target_for(metric, m0, me, v_dept);
    while mm <= t loop
      if public.staff_target_for(metric, mm, me, v_dept) is not null then
        tgt := coalesce(tgt, 0) + round(public.staff_target_for(metric, mm, me, v_dept)
               * case when mm = m0 then factor when mm < m0 and per is not null then public.staff_person_factor(per, mm) else 1 end, 2);
        if mm < m0 then v_exp := coalesce(v_exp, 0) + round(public.staff_target_for(metric, mm, me, v_dept)
               * case when per is not null then public.staff_person_factor(per, mm) else 1 end, 2);
        elsif mm = m0 and n_work > 0 then v_exp := coalesce(v_exp, 0) + round(tgt_m * factor * n_elapsed / n_work, 2);
        end if;
      end if;
      mm := (mm + interval '1 month')::date;
    end loop;
    -- an explicit quarter / year target wins over the sum of the months, less the days not worked in the months already passed
    if coalesce(p_period, 'month') <> 'month' and public.staff_target_period_for(metric, p_period, f, me, v_dept) is not null then
      tgt := public.staff_target_period_for(metric, p_period, f, me, v_dept);
      mm := f;
      while mm <= least(m0, t) loop
        tgt := tgt - coalesce(public.staff_target_for(metric, mm, me, v_dept), 0)
               * (1 - case when mm = m0 then factor when per is not null then public.staff_person_factor(per, mm) else 1 end);
        mm := (mm + interval '1 month')::date;
      end loop;
      tgt := round(greatest(tgt, 0), 2);
    end if;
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
  -- incentive: % of the salary — the month's salary (monthly) or the last month of the year with a salary (yearly)
  if coalesce(p_period, 'month') = 'year' then
    pcts := st.incentive_year_pct;
    select x.s into sal from (select public.staff_month_salary(per, g::date) s, g from generate_series(t, f, interval '-1 month') g) x
     where x.s is not null order by x.g desc limit 1;
  else
    pcts := st.incentive_month_pct;
    sal := public.staff_month_salary(per, m0);
  end if;
  return jsonb_build_object('period', coalesce(p_period, 'month'), 'from', f, 'to', t, 'month', m0, 'dept', v_dept,
    'dept_label', public.staff_dept_label(v_dept), 'name', (select name from public.admins where id = me), 'person_id', per,
    'days', jsonb_build_object('work', n_work, 'scheduled', coalesce(n_sched, 0), 'leave', coalesce(n_leave, 0), 'absent', coalesce(n_abs, 0),
                               'quiet', n_quiet, 'elapsed', n_elapsed),
    'metrics', out_metrics, 'achievement', ach_min, 'incentive_basis', basis,
    'incentive_kind', case coalesce(p_period, 'month') when 'year' then 'year' when 'month' then 'month' end,
    'salary_known', sal is not null,
    'incentives', case when coalesce(p_period, 'month') = 'quarter' then '[]'::jsonb else
      (select jsonb_agg(jsonb_build_object('tier', x.tier, 'pct', x.pct, 'amount', case when sal is not null then round(sal * x.pct / 100, 2) end,
         'reached', ach_min is not null and ach_min >= x.tier) order by x.tier)
         from unnest(array[100, 110, 120], pcts) x(tier, pct)) end,
    'commitment', jsonb_build_object('enabled', v_dept = any (st.enabled_depts), 'quarter_start', q0,
      'events', coalesce((select jsonb_agg(jsonb_build_object('from', e.from_day, 'to', e.to_day, 'occurrence', e.occurrence, 'action', e.action,
                  'days', e.days, 'status', e.status) order by e.from_day)
                  from public.staff_commitment_events e where e.admin_id = me and e.quarter_start = q0 and e.status <> 'cancelled'), '[]'::jsonb)));
end $$;

-- the employee card: own data only; nursing / customer service get the amount as a percentage only (20261201210000, kept);
-- a proposed dismissal is never shown to the employee
create or replace function public.staff_targets_my(p_period text default 'month', p_day date default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v_dept text; j jsonb; out_metrics jsonb;
begin
  if me is null then raise exception 'سجّل دخولك الأول' using errcode = '42501'; end if;
  v_dept := public.staff_target_dept(me);
  if v_dept is null then raise exception 'كارت التارجت للاستقبال والتمريض وخدمة العملاء بس' using errcode = '42501'; end if;
  j := public.staff_targets_for_admin(me, p_period, p_day);
  out_metrics := j->'metrics';
  if v_dept in ('nursing', 'customer_service') then
    select coalesce(jsonb_agg(case when x.m->>'unit' = 'money' then
             (x.m - 'actual' - 'target' - 'expected' - 'gap') || jsonb_build_object('percent_only', true,
               'expected_pct', case when (x.m->>'target')::numeric > 0 and x.m->>'expected' is not null
                                    then round(100 * (x.m->>'expected')::numeric / (x.m->>'target')::numeric) end)
           else x.m end order by x.i), '[]'::jsonb)
      into out_metrics from jsonb_array_elements(out_metrics) with ordinality x(m, i);
  end if;
  return (j - 'person_id') || jsonb_build_object('metrics', out_metrics,
    'commitment', (j->'commitment') || jsonb_build_object('events', coalesce((select jsonb_agg(e) from jsonb_array_elements(j->'commitment'->'events') e
                                                                             where e->>'action' <> 'dismissal'), '[]'::jsonb)));
end $$;

-- incentives due for a month that ended (and for the year when the month is December): computed on the server, never trusted
create function public.staff_incentives_due(p_month date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare m0 date := date_trunc('month', p_month)::date; m1 date := (date_trunc('month', p_month) + interval '1 month' - interval '1 day')::date;
        today date := clinic_reception.business_day(now()); r record; j jsonb; best jsonb; out jsonb := '[]'; k text; ref text;
begin
  if m1 >= today or m1 < (select start_day from public.staff_commitment_settings where id) then return out; end if;
  for r in select p.id person_id, p.admin_id, coalesce(a.name, p.full_name) name from clinic_people.people p join public.admins a on a.id = p.admin_id and a.active
            where p.status <> 'ended' and p.kind <> 'doctor' and public.staff_target_dept(p.admin_id) is not null order by 3 loop
    foreach k in array case when extract(month from m0) = 12 then array['month', 'year'] else array['month'] end loop
      j := public.staff_targets_for_admin(r.admin_id, k, m0);
      select x into best from jsonb_array_elements(j->'incentives') x where (x->>'reached')::boolean order by (x->>'tier')::int desc limit 1;
      if best is null then continue; end if;
      ref := case k when 'month' then 'INCENT-M-' || r.person_id || '-' || to_char(m0, 'YYYY-MM') else 'INCENT-Y-' || r.person_id || '-' || to_char(m0, 'YYYY') end;
      out := out || jsonb_build_object('admin_id', r.admin_id, 'name', r.name, 'dept_label', j->>'dept_label', 'kind', k, 'month', m0,
        'achievement', j->'achievement', 'tier', best->'tier', 'pct', best->'pct', 'amount', best->'amount',
        'status', (select a.status from clinic_people.pay_adjustments a where a.reference = ref), 'reference', ref);
    end loop;
  end loop;
  return out;
end $$;

-- 3) the nightly scan: colleagues comparison + the new ladder + the week rule as a setting
create or replace function public.staff_commitment_scan(p_day date default null, p_rebuild boolean default true) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare d_end date := coalesce(p_day, clinic_reception.business_day(now()) - 1);
        q0 date := date_trunc('quarter', d_end)::date; d date; st public.staff_commitment_settings%rowtype; pr record; dy record;
        v_start date; v_len int; occ int; ev public.staff_commitment_events%rowtype; lad record;
        created int := 0; upgraded int := 0; cancelled int := 0; seen uuid[] := '{}'; v_id uuid; v_days numeric; d0 date;
begin
  if d_end >= clinic_reception.business_day(now()) then raise exception 'الفحص للأيام اللي خلصت بس'; end if;
  select * into st from public.staff_commitment_settings where id;
  d0 := greatest(q0, st.start_day);
  if d0 > d_end then return jsonb_build_object('from', d0, 'to', d_end, 'created', 0, 'upgraded', 0, 'cancelled', 0, 'note', 'قبل يوم البدء'); end if;
  d := case when p_rebuild then d0 else d_end + 1 end;
  while d <= d_end loop
    delete from public.staff_commit_day_status where day = d;
    insert into public.staff_commit_day_status(day, person_id, status, shift_start, shift_end)
    select d, e.person_id, e.status, a.exp_start, a.exp_end from public.staff_eval_day(d) e
      left join lateral (select x.exp_start, x.exp_end from clinic_people.attendance_eval(d, now()) x where x.person_id = e.person_id limit 1) a on true
      on conflict do nothing;
    insert into public.staff_commit_days(day, center_visits, quiet, computed_at)
    select d, (select count(*) from clinic_reception.visits v join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live'
                where v.opened_at >= public.staff_bd_lo(d) and v.opened_at < public.staff_bd_lo(d + 1)), false, now()
    on conflict (day) do update set center_visits = excluded.center_visits, quiet = false, computed_at = now();
    d := d + 1;
  end loop;
  create temp table if not exists _staff_peer(person_id uuid, admin_id uuid, dept text, day date, n bigint, peer_max bigint) on commit drop;
  delete from _staff_peer;
  insert into _staff_peer select * from public.staff_peer_days(d0, d_end);
  for pr in select * from public.staff_commit_people() loop
    v_start := null; v_len := 0; occ := 0;
    for dy in select x.day, x.n, x.peer_max from _staff_peer x where x.person_id = pr.person_id order by x.day loop
      if dy.n > 0 then v_start := null; v_len := 0; continue; end if;
      -- a zero day counts only when a colleague of the same department worked that day and reached the threshold
      if coalesce(dy.peer_max, 0) < st.peer_min_cases then continue; end if;
      if v_start is null then v_start := dy.day; v_len := 0; end if;
      v_len := v_len + 1;
      if v_len = 3 then
        occ := occ + 1; select * into lad from public.staff_ladder(occ);
        select * into ev from public.staff_commitment_events e where e.person_id = pr.person_id and e.streak_start = v_start and e.kind = 'streak';
        if ev.id is null then
          insert into public.staff_commitment_events(person_id, admin_id, dept, quarter_start, streak_start, from_day, to_day, work_days, occurrence, kind, action, days, status)
          values (pr.person_id, pr.admin_id, pr.dept, q0, v_start, v_start, dy.day, 3, occ, 'streak', lad.action, lad.days,
                  case when lad.action = 'deduction' then 'proposed' else 'pending' end)
          returning id into v_id;
          created := created + 1; seen := seen || v_id;
        else
          if ev.status = 'cancelled' then
            update public.staff_commitment_events set occurrence = occ, action = lad.action, days = lad.days,
                   status = case when lad.action = 'deduction' then 'proposed' else 'pending' end, to_day = dy.day, work_days = 3, decision_note = null, updated_at = now()
             where id = ev.id;
          end if;
          seen := seen || ev.id;
        end if;
      end if;
      if v_len >= 3 and dy.day - v_start + 1 >= st.week_calendar_days then
        if st.week_extra_steps > 0 then
          select * into lad from public.staff_ladder(occ + st.week_extra_steps);
          select * into ev from public.staff_commitment_events e where e.person_id = pr.person_id and e.streak_start = v_start and e.kind = 'streak';
          if ev.status in ('pending', 'proposed') then
            update public.staff_commitment_events set action = lad.action, days = lad.days,
                   status = case when lad.action = 'deduction' then 'proposed' else 'pending' end, to_day = dy.day, work_days = v_len, updated_at = now()
             where id = ev.id and (action <> lad.action or days <> lad.days or to_day <> dy.day);
            if found then upgraded := upgraded + 1; end if;
          else
            v_days := case when lad.action = 'deduction' then lad.days - case when ev.status = 'approved' then ev.days else 0 end else 0 end;
            select id into v_id from public.staff_commitment_events e where e.person_id = pr.person_id and e.streak_start = v_start and e.kind = 'week';
            if v_id is null and (v_days > 0 or (lad.action = 'dismissal' and ev.action <> 'dismissal')) then
              insert into public.staff_commitment_events(person_id, admin_id, dept, quarter_start, streak_start, from_day, to_day, work_days, occurrence, kind, action, days, status)
              values (pr.person_id, pr.admin_id, pr.dept, q0, v_start, v_start, dy.day, v_len, occ, 'week', lad.action,
                      case when lad.action = 'deduction' then v_days else 0 end, case when lad.action = 'deduction' then 'proposed' else 'pending' end)
              returning id into v_id;
              created := created + 1;
            end if;
            if v_id is not null then seen := seen || v_id; end if;
          end if;
        end if;
        v_start := null; v_len := 0;  -- the week closes the streak
      end if;
    end loop;
  end loop;
  update public.staff_commitment_events e set status = 'cancelled', decision_note = 'اتلغى أوتوماتيك: الأيام اتغيرت (إجازة أو تصحيح)', updated_at = now()
   where e.quarter_start = q0 and e.status in ('pending', 'proposed') and e.to_day <= d_end and not (e.id = any (seen));
  get diagnostics cancelled = row_count;
  return jsonb_build_object('from', q0, 'to', d_end, 'created', created, 'upgraded', upgraded, 'cancelled', cancelled);
end $$;

-- anchored patches
create function pg_temp.or_patch(p_fn regprocedure, p_pairs text[]) returns void language plpgsql as $p$
declare def text := pg_get_functiondef(p_fn); i int; n int;
begin
  for i in 1 .. array_length(p_pairs, 1) / 2 loop
    n := (length(def) - length(replace(def, p_pairs[2*i-1], ''))) / length(p_pairs[2*i-1]);
    if n <> 1 then raise exception 'مقطع % من % موجود % مرة (المتوقع مرة واحدة)؛ الدالة اتغيرت على السيرفر', i, p_fn, n; end if;
    def := replace(def, p_pairs[2*i-1], p_pairs[2*i]);
  end loop;
  execute def;
end $p$;

-- decisions: «اطّلعت» on a proposed dismissal (nothing else happens); the deduction note names half / one / two days
select pg_temp.or_patch('public.staff_commitment_decide(uuid,text,jsonb)', array[
  $a$    if e.action <> 'verbal_warning' or e.status <> 'pending' then raise exception 'التنبيه ده اتسجّل قبل كده'; end if;$a$,
  $a$    if e.action not in ('verbal_warning', 'dismissal') or e.status <> 'pending' then raise exception 'التنبيه ده اتسجّل قبل كده'; end if;$a$,
  $a$case when e.days = 2 then 'أسبوع كامل = يومين' else 'يوم' end$a$,
  $a$case when e.days = 2 then 'يومين' when e.days = 1 then 'يوم' when e.days = 0.5 then 'نص يوم' else e.days::text || ' يوم' end$a$]);

-- board: quiet days by colleagues in the proration; the incentives due; the incentive percentages; explicit quarter / year
select pg_temp.or_patch('public.staff_targets_board(date)', array[
  $a$            'quarter', (select sum($a$,
  $a$            'quarter_explicit', public.staff_target_period_for(m, 'quarter', date_trunc('quarter', m0)::date, null, case when d = 'center' then null else d end),
            'year_explicit', public.staff_target_period_for(m, 'year', date_trunc('year', m0)::date, null, case when d = 'center' then null else d end),
            'quarter', (select sum($a$,
  $a$  dd as (select p.person_id, count(*) filter (where s.status = 'work') work,$a$,
  $a$  qd as (select z.person_id, z.day from public.staff_peer_days(m0, least(m1, today - 1)) z
           where greatest(z.n, coalesce(z.peer_max, 0)) < (select peer_min_cases from public.staff_commitment_settings where id)),
  dd as (select p.person_id, count(*) filter (where s.status = 'work' and not exists (select 1 from qd where qd.person_id = s.person_id and qd.day = s.day)) work,$a$,
  $a$'[]'::jsonb))
    into v;$a$,
  $a$'[]'::jsonb), 'incentives_due', public.staff_incentives_due(m0))
    into v;$a$]);

-- settings (peer threshold, week rule, incentive % — owner only) + «اعتمد الحافز» (pay_adjustments bonus, pending)
select pg_temp.or_patch('public.staff_targets_admin(text,jsonb)', array[
  $a$    select to_jsonb(s) into before from public.staff_commitment_settings s where s.id;$a$,
  $a$    if (p_payload ? 'incentive_month_pct' or p_payload ? 'incentive_year_pct') and not appr then
      raise exception 'نسب الحافز المالك بس اللي بيعدّلها' using errcode = '42501'; end if;
    select to_jsonb(s) into before from public.staff_commitment_settings s where s.id;$a$,
  $a$      incentive_basis = coalesce(nullif(p_payload->>'incentive_basis', ''), incentive_basis),$a$,
  $a$      incentive_basis = coalesce(nullif(p_payload->>'incentive_basis', ''), incentive_basis),
      peer_min_cases = coalesce(nullif(p_payload->>'peer_min_cases', '')::int, peer_min_cases),
      week_extra_steps = coalesce(nullif(p_payload->>'week_extra_steps', '')::int, week_extra_steps),
      incentive_month_pct = case when p_payload ? 'incentive_month_pct' then array(select x::numeric from jsonb_array_elements_text(p_payload->'incentive_month_pct') x)::numeric(5,2)[] else incentive_month_pct end,
      incentive_year_pct = case when p_payload ? 'incentive_year_pct' then array(select x::numeric from jsonb_array_elements_text(p_payload->'incentive_year_pct') x)::numeric(5,2)[] else incentive_year_pct end,$a$,
  $a$  elsif p_action in ('incentive_approve', 'incentive_reject') then$a$,
  $a$  elsif p_action = 'incentive_pay' then
    if not public.staff_targets_can_manage() then raise exception 'اعتماد الحافز للمالك والمدير العام والسوبر أدمن والموارد البشرية' using errcode = '42501'; end if;
    if (p_payload->>'admin_id')::uuid = me then raise exception 'مينفعش تعتمد حافز لنفسك' using errcode = '42501'; end if;
    declare d jsonb; x jsonb; per uuid; m date := date_trunc('month', (p_payload->>'month')::date)::date; begin
      select e into x from jsonb_array_elements(public.staff_incentives_due(m)) e
       where e->>'admin_id' = p_payload->>'admin_id' and e->>'kind' = coalesce(p_payload->>'kind', 'month');
      if x is null then raise exception 'الموظف ده مالوش حافز مستحق في الفترة دي'; end if;
      if x->>'amount' is null or (x->>'amount')::numeric <= 0 then raise exception 'الموظف مالوش عقد عمل معتمد بمرتب للشهر ده — حدده من الموارد البشرية الأول'; end if;
      if x->>'status' is not null then raise exception 'الحافز ده اتسجّل قبل كده'; end if;
      select id into per from clinic_people.people where admin_id = (p_payload->>'admin_id')::uuid;
      insert into clinic_people.pay_adjustments(person_id, month, kind, amount, reference, note, status, created_by)
      values (per, case when x->>'kind' = 'year' then (date_trunc('year', m) + interval '11 months')::date else m end, 'bonus', (x->>'amount')::numeric,
              x->>'reference', 'حافز ' || case when x->>'kind' = 'year' then 'سنوي ' || to_char(m, 'YYYY') else 'شهري ' || to_char(m, 'YYYY-MM') end
              || ': تحقيق ' || (x->>'tier') || '% = ' || (x->>'pct') || '% من الراتب', 'pending', me);
      insert into public.report_access_audit(report_code, actor, before, after) values ('staff_incentive_pay', me, '{}'::jsonb, x);
    end;
  elsif p_action in ('incentive_approve', 'incentive_reject') then$a$]);

-- report_targets_admin: payload period ('month' default / 'quarter' / 'year'); the row starts on the period's first day
do $$ declare def text := pg_get_functiondef('public.report_targets_admin(text,jsonb)'::regprocedure); n int; begin
  n := (length(def) - length(replace(def, 'else v_month end', ''))) / length('else v_month end');
  if n <> 2 then raise exception 'report_targets_admin اتغيرت على السيرفر (else v_month end × %)', n; end if;
  def := replace(def, 'else v_month end', 'else v_start end');
  execute def;
end $$;
select pg_temp.or_patch('public.report_targets_admin(text,jsonb)', array[
  $a$v_metric text := p_payload->>'metric';$a$,
  $a$v_metric text := p_payload->>'metric'; v_period text := coalesce(nullif(p_payload->>'period', ''), 'month'); v_start date;$a$,
  $a$    if public.report_metric_meta(v_metric) is null then raise exception 'مؤشر غير معروف'; end if;$a$,
  $a$    if public.report_metric_meta(v_metric) is null then raise exception 'مؤشر غير معروف'; end if;
    if v_period not in ('month', 'quarter', 'year') then raise exception 'المدة لازم شهر أو 3 شهور أو سنة'; end if;
    if v_period <> 'month' and v_metric = 'campaign_cost_per_booking' then raise exception 'تارجت الحملة شهري بس'; end if;
    v_start := case v_period when 'quarter' then date_trunc('quarter', v_month)::date when 'year' then date_trunc('year', v_month)::date else v_month end;$a$,
  $a$t.status <> 'rejected';$a$,
  $a$t.status <> 'rejected' and t.period = v_period;$a$,
  $a$insert into public.report_targets(metric, month,$a$,
  $a$insert into public.report_targets(metric, period, month,$a$,
  $a$values (v_metric, case when$a$,
  $a$values (v_metric, v_period, case when$a$,
  $a$'metric', t.metric, 'campaign_code', t.campaign_code,$a$,
  $a$'metric', t.metric, 'period', t.period, 'campaign_code', t.campaign_code,$a$]);
-- the month report keeps monthly targets only
select pg_temp.or_patch('public.report_targets_vs_actual(date,uuid)', array[
  $a$     where t.status = 'approved' and (t.month = m or t.month is null)$a$,
  $a$     where t.status = 'approved' and t.period = 'month' and (t.month = m or t.month is null)$a$]);

revoke all on function public.staff_target_period_for(text, text, date, uuid, text) from public, anon, authenticated;
revoke all on function public.staff_ladder(integer), public.staff_month_salary(uuid, date), public.staff_peer_days(date, date),
  public.staff_targets_for_admin(uuid, text, date), public.staff_incentives_due(date) from public, anon, authenticated;
revoke all on function public.staff_person_factor(uuid, date), public.staff_commitment_scan(date, boolean) from public, anon, authenticated;
revoke all on function public.staff_targets_my(text, date) from public, anon;
grant execute on function public.staff_targets_my(text, date) to authenticated;
commit;
