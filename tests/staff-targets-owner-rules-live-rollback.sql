-- Live rollback test for 20261201220000_staff_targets_owner_rules.sql (owner 2026-12-01: incentive = % of salary, quiet day =
-- compared with colleagues, ladder ½ day / 1 / 2 / «فصل مقترح»; rule 9). Run the WHOLE file as postgres, AFTER 20261201200000 +
-- 20261201210000 and BEFORE this apply. ONE transaction, ends with ROLLBACK — nothing is kept (no bonus or deduction reaches payroll).
-- Real accounts (login = admins.user_id, main or extra role): owner, general manager, HR (or owner), two real reception employees
-- (R1 = the one tested, R2 = the colleague), nursing + customer service for the card. Inside this transaction only, the daily
-- «حالات» and the month's actuals come from a test table (staff_day_counts / staff_metric_actual swapped) and a test employment
-- contract (salary 6000) + pay rule are added, so the numbers are known:
--   A) Q1 2026, R2 works every day with 5: R1's zero streaks → #1 warning, #2 warning, #3 half day, #4 one day, #5 two days,
--      #6 «فصل مقترح»; R1 zero while R2 on leave (alone) → nothing; R1 zero while R2 has 1 (< 3, everyone low) → nothing;
--   B) Q2 2026: the counter starts again (#1 warning, #2 warning) and a whole week of zero → #3 half day goes up one rung → one day;
--   C) decisions: «اطّلعت» on the dismissal (no payroll row), approve refused on it; half day approved = 0.5 × absence day;
--      the employee card never shows the dismissal; the board (owner) does;
--   D) incentive: card month = 2 / 3.5 / 5 % with amounts 120 / 210 / 300 (to its owner), year = 5 / 6 / 7 %; incentives due (January)
--      → «اعتمد الحافز» by HR writes ONE pay_adjustments bonus 300 pending (INCENT-M-…); twice refused; a non-manager refused;
--      incentive % changed by the GM refused, by the owner accepted;
--   E) the rollback body restores the saved functions / constraints / columns.
--   F) explicit quarter / year targets: stored on the period's first day, used instead of the sum of months, not in the month report;
--      the colleague must be in the SAME SHIFT (different shift → nothing, overlapping shift → counts).
-- Output: one table (step, ok, detail).
do $g$ begin
  if not exists (select 1 from public.staff_targets_saved_defs where sig = 'amount_percent:public.staff_targets_my(text,date)') then
    raise exception 'apply 20261201200000 and 20261201210000 first'; end if;
  if to_regprocedure('public.staff_targets_for_admin(uuid,text,date)') is not null then raise exception '20261201220000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;

-- ===== migration body (20261201220000_staff_targets_owner_rules.sql) =====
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
-- ===== end of migration body =====
insert into _r(step, ok, detail) values ('0 migration body applied', to_regprocedure('public.staff_targets_for_admin(uuid,text,date)') is not null, null);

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
  insert into public._st_people values
    ('owner', (select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and user_id is not null), null),
    ('gm', (select a.id from public.admins a where a.active and a.user_id is not null and a.id <> 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'
             and (a.role = 'general_manager' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'general_manager'))
             and not exists (select 1 from public.report_target_approvers x where x.admin_id = a.id) order by (a.role = 'general_manager') desc, a.name limit 1), null),
    ('hr', coalesce((select a.id from public.admins a where a.active and a.user_id is not null and a.has_hr_access and a.role not in ('super_admin', 'general_manager')
             and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'general_manager')) order by a.name limit 1),
             'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'), null);
  insert into public._st_people
  select d || x.k, x.id, x.person_id from unnest(array['reception', 'nursing', 'customer_service']) d
   cross join lateral (select row_number() over (order by (a.role = d) desc, a.name)::text k, a.id, pp.id person_id
                         from public.admins a join clinic_people.people pp on pp.admin_id = a.id and pp.status <> 'ended' and pp.kind <> 'doctor'
                        where a.active and a.user_id is not null and public.staff_target_dept(a.id) = d and not a.has_hr_access
                          and a.role not in ('super_admin', 'general_manager', 'financial_manager')
                          and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'general_manager', 'financial_manager'))
                          and not exists (select 1 from public.report_target_approvers x where x.admin_id = a.id)
                        order by (a.role = d) desc, a.name limit case when d = 'reception' then 2 else 1 end) x;
end $p$;
create function pg_temp.who(p_k text) returns uuid language sql as $f$ select admin_id from public._st_people where k = p_k $f$;
create function pg_temp.pid(p_k text) returns uuid language sql as $f$ select person_id from public._st_people where k = p_k $f$;
insert into _r(step, ok, detail) select '0 real accounts: owner, GM, HR, 2 reception (R1, R2), nursing, customer service',
  count(admin_id) filter (where k in ('owner', 'gm', 'hr', 'reception1', 'reception2', 'nursing1', 'customer_service1')) = 7,
  string_agg(k || '=' || coalesce(left(admin_id::text, 8), 'none'), ' ' order by k) from public._st_people;

-- test data inside this transaction only
create table public._st_cnt(admin_id uuid, dept text, day date, n bigint);
create or replace function public.staff_day_counts(p_from date, p_to date) returns table(admin_id uuid, dept text, day date, n bigint)
language sql stable security definer set search_path = pg_catalog, public as $f$ select c.admin_id, c.dept, c.day, c.n from public._st_cnt c where c.day between p_from and p_to $f$;
create or replace function public.staff_metric_actual(p_metric text, p_from date, p_to date, p_admin uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $f$
  select coalesce(sum(c.n), 0) * case when p_metric in ('reception_collected', 'nursing_revenue', 'cs_revenue', 'branch_revenue') then 100 else 1 end
    from public._st_cnt c where c.admin_id = p_admin and c.day between p_from and p_to $f$;
update public.staff_commitment_settings set start_day = '2026-01-01';
do $t$ declare d date; z date[]; r2 int; begin
  z := array['2026-01-05','2026-01-06','2026-01-07','2026-01-12','2026-01-13','2026-01-14','2026-01-19','2026-01-20','2026-01-21',
             '2026-01-26','2026-01-27','2026-01-28','2026-02-02','2026-02-03','2026-02-04','2026-02-09','2026-02-10','2026-02-11',
             '2026-02-16','2026-02-17','2026-02-18','2026-02-23','2026-02-24','2026-02-25',
             '2026-03-02','2026-03-03','2026-03-04','2026-03-09','2026-03-10','2026-03-11',
             '2026-04-06','2026-04-07','2026-04-08','2026-04-13','2026-04-14','2026-04-15',
             '2026-04-19','2026-04-20','2026-04-21','2026-04-22','2026-04-23','2026-04-25']::date[];
  for d in select g::date from generate_series('2026-01-01'::date, '2026-04-30'::date, interval '1 day') g loop
    insert into public.staff_commit_days(day) values (d) on conflict do nothing;
    if extract(dow from d) = 5 or pg_temp.pid('reception1') is null or pg_temp.pid('reception2') is null then continue; end if;  -- Friday: no shift
    -- shifts: Mar 2–4 R1 09–15 / R2 16–22 (different shifts → R1 alone in his shift → nothing); Mar 9–11 R1 09–15 / R2 12–18 (same shift)
    insert into public.staff_commit_day_status(day, person_id, status, shift_start, shift_end) values (d, pg_temp.pid('reception1'), 'work',
      case when d between '2026-03-02' and '2026-03-11' then (d + time '09:00') at time zone 'Africa/Cairo' end,
      case when d between '2026-03-02' and '2026-03-11' then (d + time '15:00') at time zone 'Africa/Cairo' end) on conflict do nothing;
    insert into public.staff_commit_day_status(day, person_id, status, shift_start, shift_end)
    values (d, pg_temp.pid('reception2'), case when d between '2026-02-16' and '2026-02-18' then 'leave' else 'work' end,
      case when d between '2026-03-02' and '2026-03-04' then (d + time '16:00') at time zone 'Africa/Cairo' when d between '2026-03-09' and '2026-03-11' then (d + time '12:00') at time zone 'Africa/Cairo' end,
      case when d between '2026-03-02' and '2026-03-04' then (d + time '22:00') at time zone 'Africa/Cairo' when d between '2026-03-09' and '2026-03-11' then (d + time '18:00') at time zone 'Africa/Cairo' end) on conflict do nothing;
    if not d = any (z) then insert into public._st_cnt values (pg_temp.who('reception1'), 'reception', d, 4); end if;
    r2 := case when d between '2026-02-16' and '2026-02-18' then 0 when d between '2026-02-23' and '2026-02-25' then 1 else 5 end;
    if r2 > 0 then insert into public._st_cnt values (pg_temp.who('reception2'), 'reception', d, r2); end if;
  end loop;
end $t$;

-- A + B) the scan
do $t$ declare r text; begin
  begin r := public.staff_commitment_scan('2026-03-31', false)::text; exception when others then r := 'ERR: ' || sqlerrm; end;
  insert into _r(step, ok, detail) values ('A scan Q1 2026', r not like 'ERR%', r);
  begin r := public.staff_commitment_scan('2026-04-30', false)::text; exception when others then r := 'ERR: ' || sqlerrm; end;
  insert into _r(step, ok, detail) values ('B scan Q2 2026', r not like 'ERR%', r);
  begin r := public.staff_commitment_scan('2026-03-31', false)::text; exception when others then r := 'ERR: ' || sqlerrm; end;
  insert into _r(step, ok, detail) values ('A scan Q1 again = idempotent', r like '%"created": 0%' and r like '%"upgraded": 0%' and r like '%"cancelled": 0%', r);
end $t$;
insert into _r(step, ok, detail)
select 'A ladder: warning, warning, ½ day, 1 day, 2 days, «فصل مقترح» — alone / everyone-low / other-shift days ignored, same shift counts',
  coalesce(string_agg(e.action || ':' || e.days, ' | ' order by e.from_day), '') = 'verbal_warning:0.0 | verbal_warning:0.0 | deduction:0.5 | deduction:1.0 | deduction:2.0 | dismissal:0.0 | dismissal:0.0'
  and not exists (select 1 from public.staff_commitment_events x where x.admin_id = pg_temp.who('reception1') and x.from_day = '2026-03-02')
  and exists (select 1 from public.staff_commitment_events x where x.admin_id = pg_temp.who('reception1') and x.from_day = '2026-03-09'),
  coalesce(string_agg(e.from_day || ' #' || e.occurrence || ' ' || e.action || ' ' || e.days || ' ' || e.status, ' | ' order by e.from_day), 'none')
  from public.staff_commitment_events e where e.admin_id = pg_temp.who('reception1') and e.quarter_start = '2026-01-01';
insert into _r(step, ok, detail)
select 'B Q2 starts again; a whole week of zero: ½ day → 1 day (one rung up, setting)',
  coalesce(string_agg(e.action || ':' || e.days || ':' || e.status, ' | ' order by e.from_day), '') = 'verbal_warning:0.0:pending | verbal_warning:0.0:pending | deduction:1.0:proposed',
  coalesce(string_agg(e.from_day || '→' || e.to_day || ' #' || e.occurrence || ' ' || e.action || ' ' || e.days, ' | ' order by e.from_day), 'none')
  from public.staff_commitment_events e where e.admin_id = pg_temp.who('reception1') and e.quarter_start = '2026-04-01';
insert into _r(step, ok, detail)
select 'A the colleague (R2) gets nothing (he worked)', count(*) = 0, count(*)::text from public.staff_commitment_events e where e.admin_id = pg_temp.who('reception2');

-- C) decisions
create function pg_temp.ev(p_occ int, p_q date default '2026-01-01') returns uuid language sql as $f$
  select id from public.staff_commitment_events where admin_id = pg_temp.who('reception1') and occurrence = p_occ and quarter_start = p_q and kind = 'streak' $f$;
do $t$ declare x text; begin
  x := pg_temp.as_call(pg_temp.who('gm'), format($$select public.staff_commitment_decide(%L, 'approve')::text$$, pg_temp.ev(6)));
  insert into _r(step, ok, detail) values ('C «فصل مقترح» cannot be approved (never executed)', x like 'ERR%', x);
  x := pg_temp.as_call(pg_temp.who('reception1'), format($$select public.staff_commitment_decide(%L, 'notify')::text$$, pg_temp.ev(6)));
  insert into _r(step, ok, detail) values ('C the employee cannot touch it', x like 'ERR%', x);
  x := pg_temp.as_call(pg_temp.who('hr'), format($$select public.staff_commitment_decide(%L, 'notify')::text$$, pg_temp.ev(6)));
  insert into _r(step, ok, detail) values ('C HR «اطّلعت» → notified, nothing in payroll', x like '%"notified"%'
    and not exists (select 1 from clinic_people.pay_adjustments where reference = 'COMMIT-' || pg_temp.ev(6)), x);
  insert into clinic_people.pay_rules(person_id, valid_from, valid_to, absence_day, note, status, created_by)
  values (pg_temp.pid('reception1'), '2026-01-01', '2026-01-31', 200, 'قاعدة تجربة — تتراجع', 'approved', pg_temp.who('owner'));
  x := pg_temp.as_call(pg_temp.who('gm'), format($$select public.staff_commitment_decide(%L, 'approve')::text$$, pg_temp.ev(3)));
  insert into _r(step, ok, detail) values ('C ½ day approved = 0.5 × absence day (100), pending in payroll', x like '%"amount": 100.00%'
    and exists (select 1 from clinic_people.pay_adjustments where reference = 'COMMIT-' || pg_temp.ev(3) and note like '%نص يوم%' and status = 'pending'), x);
  x := pg_temp.as_call(pg_temp.who('reception1'), $$select (public.staff_targets_my('month', '2026-02-15')->'commitment')::text$$);
  insert into _r(step, ok, detail) values ('C the employee card never shows the dismissal', x not like 'ERR%' and x like '%deduction%' and x not like '%dismissal%', left(x, 200));
  x := pg_temp.as_call(pg_temp.who('owner'), $$select (public.staff_targets_board('2026-02-01')->'queue')::text$$);
  insert into _r(step, ok, detail) values ('C the board shows the deductions waiting (owner)', x like '%deduction%', left(x, 160));
end $t$;

-- D) incentive = % of salary
do $t$ declare x text; j jsonb; subj text; begin
  select coalesce(finance_subject, 'ST-TEST-' || left(id::text, 8)) into subj from clinic_people.people where id = pg_temp.pid('reception2');
  update clinic_people.people set finance_subject = subj where id = pg_temp.pid('reception2') and finance_subject is null;
  begin
    insert into clinic_finance.business_requests(kind, subject, reference, amount, payload, created_by, token, status)
    values ('employment', subj, 'ST-TEST-' || gen_random_uuid(), 6000, '{"from":"2026-01-01","to":"2026-12-31"}', pg_temp.who('owner'), gen_random_uuid(), 'approved');
  exception when others then insert into _r(step, ok, detail) values ('D test employment contract (salary 6000)', false, sqlerrm); return;
  end;
  x := pg_temp.as_call(pg_temp.who('owner'), $$select (public.report_targets_admin('set', '{"metric":"reception_arrivals","admin_id":"$$ || pg_temp.who('reception2') || $$","target":50,"month":"2026-01-01"}'))->>'month'$$);
  x := pg_temp.as_call(pg_temp.who('owner'), $$select (public.report_targets_admin('set', '{"metric":"reception_collected","admin_id":"$$ || pg_temp.who('reception2') || $$","target":5000,"month":"2026-01-01"}'))->>'month'$$);
  insert into _r(step, ok, detail) values ('D owner sets R2''s January targets', x = '2026-01-01', x);
  x := pg_temp.as_call(pg_temp.who('reception2'), $$select (public.staff_targets_my('month', '2026-01-15')->'incentives')::text$$);
  insert into _r(step, ok, detail) values ('D card (month): 2 / 3.5 / 5 % of 6000 = 120 / 210 / 300, reached', x like '%"pct": 2.00%' and x like '%"amount": 120.00%'
    and x like '%"amount": 210.00%' and x like '%"amount": 300.00%' and x like '%"reached": true%', x);
  x := pg_temp.as_call(pg_temp.who('reception2'), $$select (public.staff_targets_my('year', '2026-01-15')->'incentives')::text$$);
  insert into _r(step, ok, detail) values ('D card (year): 5 / 6 / 7 % of the last month''s salary = 300 / 360 / 420', x like '%"amount": 300.00%' and x like '%"amount": 420.00%', x);
  x := pg_temp.as_call(pg_temp.who('owner'), $$select (public.staff_targets_board('2026-01-01')->'incentives_due')::text$$);
  insert into _r(step, ok, detail) values ('D board: incentives due for January (R2, 120 % → 5 % = 300)', x like '%"amount": 300.00%' and x like '%INCENT-M-%', left(x, 220));
  x := pg_temp.as_call(pg_temp.who('reception1'), format($$select public.staff_targets_admin('incentive_pay', '{"admin_id":"%s","kind":"month","month":"2026-01-01"}')::text$$, pg_temp.who('reception2')));
  insert into _r(step, ok, detail) values ('D a non-manager cannot approve an incentive', x like 'ERR%', x);
  x := pg_temp.as_call(pg_temp.who('hr'), format($$select public.staff_targets_admin('incentive_pay', '{"admin_id":"%s","kind":"month","month":"2026-01-01"}')::text$$, pg_temp.who('reception2')));
  insert into _r(step, ok, detail) values ('D HR «اعتمد الحافز» → ONE bonus 300 pending in payroll', x like '%"ok"%'
    and (select count(*) from clinic_people.pay_adjustments where reference like 'INCENT-M-' || pg_temp.pid('reception2') || '-2026-01' and kind = 'bonus' and amount = 300 and status = 'pending') = 1, x);
  x := pg_temp.as_call(pg_temp.who('hr'), format($$select public.staff_targets_admin('incentive_pay', '{"admin_id":"%s","kind":"month","month":"2026-01-01"}')::text$$, pg_temp.who('reception2')));
  insert into _r(step, ok, detail) values ('D the same incentive twice → refused', x like 'ERR%', x);
  x := pg_temp.as_call(pg_temp.who('gm'), $$select public.staff_targets_admin('settings', '{"reason":"تجربة","incentive_month_pct":[3,4,6]}')::text$$);
  insert into _r(step, ok, detail) values ('D incentive % changed by the GM → refused (owner only)', x like 'ERR%', x);
  x := pg_temp.as_call(pg_temp.who('owner'), $$select public.staff_targets_admin('settings', '{"reason":"تجربة","incentive_month_pct":[3,4,6],"peer_min_cases":4,"week_extra_steps":0}')::text$$);
  insert into _r(step, ok, detail) values ('D owner changes incentive % / colleague threshold / week rule', x like '%"ok"%'
    and (select incentive_month_pct = array[3, 4, 6]::numeric(5,2)[] and peer_min_cases = 4 and week_extra_steps = 0 from public.staff_commitment_settings where id), x);
  foreach x in array array['nursing1', 'customer_service1'] loop
    insert into _r(step, ok, detail) select 'D ' || x || ' card answers (amount still % only)', y not like 'ERR%'
      and not exists (select 1 from jsonb_array_elements(y::jsonb->'metrics') e where e->>'unit' = 'money' and (e ? 'actual' or e ? 'target' or e ? 'gap' or e ? 'expected'))
      and exists (select 1 from jsonb_array_elements(y::jsonb->'metrics') e where e->>'unit' = 'money' and (e->>'percent_only')::boolean), left(y, 120)
      from (select pg_temp.as_call(pg_temp.who(x), $$select public.staff_targets_my('month')::text$$) y) z;
  end loop;
end $t$;

-- F) explicit quarter / year targets
do $t$ declare x text; v numeric; begin
  x := pg_temp.as_call(pg_temp.who('owner'), $$select (public.report_targets_admin('set', '{"metric":"reception_arrivals","admin_id":"$$ || pg_temp.who('reception2') || $$","target":9999,"month":"2026-01-15","period":"year"}'))->>'month'$$);
  insert into _r(step, ok, detail) values ('F owner sets an explicit year target (stored on 2026-01-01, approved)', x not like 'ERR%'
    and exists (select 1 from public.report_targets where period = 'year' and month = '2026-01-01' and target = 9999 and status = 'approved')
    and not exists (select 1 from public.report_targets where period = 'year' and target = 9999 and month <> '2026-01-01'),
    'sent month 2026-01-15 → stored on ' || coalesce((select string_agg(month::text, ',') from public.report_targets where period = 'year' and target = 9999), 'nothing'));
  x := pg_temp.as_call(pg_temp.who('owner'), $$select (public.report_targets_admin('set', '{"metric":"reception_arrivals","role":"reception","target":777,"month":"2026-02-01","period":"quarter"}'))->>'month'$$);
  insert into _r(step, ok, detail) values ('F owner sets an explicit quarter target for the role (stored on 2026-01-01)', x not like 'ERR%'
    and exists (select 1 from public.report_targets where period = 'quarter' and month = '2026-01-01' and target = 777)
    and not exists (select 1 from public.report_targets where period = 'quarter' and target = 777 and month <> '2026-01-01'),
    'sent month 2026-02-01 → stored on ' || coalesce((select string_agg(month::text, ',') from public.report_targets where period = 'quarter' and target = 777), 'nothing'));
  x := pg_temp.as_call(pg_temp.who('gm'), $$select (public.report_targets_admin('set', '{"metric":"branch_visits","target":4000,"month":"2026-01-01","period":"year"}'))->>'month'$$);
  insert into _r(step, ok, detail) values ('F GM proposes the center year target (pending)', x not like 'ERR%'
    and exists (select 1 from public.report_targets where metric = 'branch_visits' and period = 'year' and status = 'pending'), x);
  x := pg_temp.as_call(pg_temp.who('owner'), $$select (public.report_targets_admin('set', '{"metric":"reception_arrivals","role":"reception","target":1,"period":"week"}'))->>'month'$$);
  insert into _r(step, ok, detail) values ('F unknown period refused', x like 'ERR%', x);
  x := pg_temp.as_call(pg_temp.who('reception2'), $$select public.staff_targets_my('year', '2026-01-15')::text$$);
  select (e->>'target')::numeric into v from jsonb_array_elements(x::jsonb->'metrics') e where e->>'metric' = 'reception_arrivals';
  insert into _r(step, ok, detail) values ('F explicit year target (R2): card year target = 9999, not the sum of months', v = 9999, coalesce(v::text, left(x, 200)));
  x := pg_temp.as_call(pg_temp.who('owner'), $$select (public.staff_targets_board('2026-02-01')->'depts'->0->'metrics'->0)::text$$);
  insert into _r(step, ok, detail) values ('F board: explicit quarter (777) next to the monthly figures', x like '%"quarter_explicit": 777%', x);
  insert into _r(step, ok, detail) select 'F month report keeps monthly targets only',
    not (public.report_targets_vs_actual('2026-01-01', null)::text like '%9999%') and not (public.report_targets_vs_actual('2026-01-01', null)::text like '%777%'), null;
end $t$;

-- test-only swaps go away before the rollback body (the saved bodies are restored from 20261201200000 here)
drop table public._st_cnt;
drop table public._st_people;
create or replace function public.staff_day_counts(p_from date, p_to date)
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
create or replace function public.staff_metric_actual(p_metric text, p_from date, p_to date, p_admin uuid) returns numeric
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

-- ===== rollback body (supabase/rollbacks/20261201220000_staff_targets_owner_rules.rollback.sql) =====
do $$ begin
  if to_regprocedure('public.staff_targets_for_admin(uuid,text,date)') is null then raise exception 'الملف ده مش متطبّق'; end if;
end $$;
delete from public.staff_commitment_events where action = 'dismissal';
alter table public.staff_commitment_events drop constraint staff_commitment_events_action_check,
  drop constraint staff_commitment_events_days_action_check, drop constraint staff_commitment_events_status_action_check;
do $$ declare r record; begin
  for r in select sig, def from public.staff_targets_saved_defs where sig like 'owner_rules:constraint:%' loop
    execute format('alter table public.staff_commitment_events add constraint %I %s', substr(r.sig, length('owner_rules:constraint:') + 1), r.def);
  end loop;
  for r in select def from public.staff_targets_saved_defs where sig like 'owner_rules:public.%' loop execute r.def; end loop;
end $$;
drop function public.staff_incentives_due(date);
drop function public.staff_target_period_for(text, text, date, uuid, text);
delete from public.report_targets where period <> 'month';
alter table public.report_targets drop constraint report_targets_period_start_check;
drop index public.report_targets_uq;
alter table public.report_targets drop column period;
do $$ begin execute (select def from public.staff_targets_saved_defs where sig = 'owner_rules:index:report_targets_uq'); end $$;
alter table public.staff_commit_day_status drop column shift_start, drop column shift_end;
drop function public.staff_targets_for_admin(uuid, text, date);
drop function public.staff_peer_days(date, date);
drop function public.staff_month_salary(uuid, date);
drop function public.staff_ladder(integer);
alter table public.staff_commitment_settings drop column peer_min_cases, drop column week_extra_steps,
  drop column incentive_month_pct, drop column incentive_year_pct;
comment on column public.staff_commitment_settings.quiet_day_visits is null;
delete from public.staff_targets_saved_defs where sig like 'owner_rules:%';
-- ===== end of rollback body =====
insert into _r(step, ok, detail) values ('E rollback body: helpers gone, functions / constraints / columns restored',
  to_regprocedure('public.staff_targets_for_admin(uuid,text,date)') is null and to_regprocedure('public.staff_ladder(integer)') is null
  and pg_get_functiondef('public.staff_commitment_scan(date,boolean)'::regprocedure) not like '%peer_min_cases%'
  and pg_get_functiondef('public.staff_targets_my(text,date)'::regprocedure) like '%percent_only%'
  and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'staff_commitment_settings' and column_name = 'peer_min_cases')
  and exists (select 1 from pg_constraint where conrelid = 'public.staff_commitment_events'::regclass and pg_get_constraintdef(oid) like '%verbal_warning%')
  and not exists (select 1 from pg_constraint where conname = 'staff_commitment_events_action_check' and pg_get_constraintdef(oid) like '%dismissal%')
  and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'report_targets' and column_name = 'period')
  and pg_get_functiondef('public.report_targets_vs_actual(date,uuid)'::regprocedure) not like '%period%', null);
insert into _r(step, ok, detail)
  select x, false, 'did not run' from unnest(array['0 migration body applied', 'A scan Q1 2026',
    'A ladder: warning, warning, ½ day, 1 day, 2 days, «فصل مقترح» — alone / everyone-low / other-shift days ignored, same shift counts',
    'F explicit year target (R2): card year target = 9999, not the sum of months', 'F month report keeps monthly targets only',
    'B Q2 starts again; a whole week of zero: ½ day → 1 day (one rung up, setting)', 'C HR «اطّلعت» → notified, nothing in payroll',
    'C ½ day approved = 0.5 × absence day (100), pending in payroll', 'D HR «اعتمد الحافز» → ONE bonus 300 pending in payroll',
    'E rollback body: helpers gone, functions / constraints / columns restored']) x
  where not exists (select 1 from _r where step = x);
select step, ok, detail from _r order by n;
rollback;
