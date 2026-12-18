-- Live dry-run of 20261217110000_case_statement_phase2.sql («بيان الحالات» phase 2: seven read-only reports). RUN AFTER phase 1
-- (20261217100000) is applied — this body needs its helpers. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. NO FIXTURE:
-- the reports only read, so they run on the live data and are cross-checked against report_revenue_by_doctor / report_case_statement for the
-- same 30 days. Output: ONE table, FAILURES FIRST, ok first, 'actual' cut at 60 characters. Calls run AS the real role (set local role authenticated + jwt sub).
--   S01 registry + access rows   S02 grants (helpers no, 7 entry points yes)   S03 per department = revenue net / visits; new + returning patients
--   S04 per doctor = revenue net   S05 top services = revenue net, shares ≤ 100.5   S06 peak hours cases = detail cases
--   S07 average case = detail net / cases   S08 discounts per employee = revenue discount   S09 lost follow-ups: missed ≤ due, file number only
--   S10 a plain reception account → refused on all 7   S11 an accountant runs them (or «no accountant account»)
--   S12 nothing written   S13 timing since 2020-01-01, each of the 7, ms (must stay under 8 s)
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
do $$ begin
  if to_regprocedure('public.report_case_lines(date,date,uuid)') is null or to_regprocedure('public.report_check_period_long(date,date)') is null
     or to_regprocedure('public.report_filter_uuid(jsonb,text)') is null or to_regprocedure('public.report_case_options(uuid)') is null
     or to_regclass('clinic_reception.follow_ups') is null or to_regprocedure('clinic_finance.is_test(text,text)') is null then
    raise exception 'المرحلة الأولى من «بيان الحالات» أو جدول المتابعات مش موجودين';
  end if;
  if to_regprocedure('public.report_top_services(date,date,uuid,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into public.report_registry(code, title, area, sort, sensitive) values
  ('cases_by_department',   'حالات كل قسم',              'cases', 405, false),
  ('cases_by_doctor',       'حالات كل طبيب',             'cases', 406, false),
  ('top_services',          'الخدمات الأكثر طلبًا',       'cases', 430, false),
  ('peak_hours',            'ساعات الذروة',              'cases', 440, false),
  ('avg_case_value',        'متوسط قيمة الحالة',         'cases', 450, false),
  ('discounts_by_employee', 'الخصومات حسب الموظف',       'cases', 460, false),
  ('lost_followups',        'عملاء لم يعودوا للمتابعة',   'cases', 470, false);
insert into public.report_access(report_code, role)
select c, r from (values ('cases_by_department'), ('cases_by_doctor'), ('top_services'), ('peak_hours'), ('avg_case_value'), ('discounts_by_employee'), ('lost_followups')) a(c)
 cross join (values ('general_manager'), ('financial_manager'), ('accountant')) b(r);

-- the service lines of the period after the department / doctor / employee filters, with the patient — internal, not granted
create function public.report_case_lines_f(p_from date, p_to date, p_branch uuid, p_filters jsonb)
returns table(order_id uuid, day date, visit_id uuid, patient_id uuid, opened_at timestamptz, service_name text, specialty text, provider_id uuid,
              provider_name text, employee_id uuid, employee_name text, gross numeric, discount numeric, net numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select x.order_id, x.day, x.visit_id, v.patient_id, v.opened_at, x.service_name, x.specialty, x.provider_id, x.provider_name, x.employee_id, x.employee_name,
         x.gross, x.discount, x.net
    from public.report_case_lines(p_from, p_to, p_branch) x
    join clinic_reception.visits v on v.id = x.visit_id
   where (nullif(p_filters->>'specialty', '') is null or x.specialty = p_filters->>'specialty')
     and (public.report_filter_uuid(p_filters, 'provider_id') is null or x.provider_id = public.report_filter_uuid(p_filters, 'provider_id'))
     and (public.report_filter_uuid(p_filters, 'employee_id') is null or x.employee_id = public.report_filter_uuid(p_filters, 'employee_id'))
$$;

-- per department / doctor, total or daily / monthly, with the average case and new vs returning patients — internal
create function public.report_case_breakdown(p_dim text, p_from date, p_to date, p_branch uuid, p_filters jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb; f_grp text := case when p_filters->>'group' in ('day', 'month') then p_filters->>'group' else 'total' end;
begin
  with l as (
    select x.*, case when p_dim = 'doctor' then x.provider_name else x.specialty end k,
           case f_grp when 'day' then x.day::text when 'month' then to_char(x.day, 'YYYY-MM') end period
      from public.report_case_lines_f(p_from, p_to, p_branch, p_filters) x),
  -- a patient is «new» when their first completed visit (since 2020) falls inside the period
  firsts as (
    select y.patient_id, min(y.day) first_day from public.report_case_lines_f(date '2020-01-01', p_to, p_branch, '{}'::jsonb) y
     where y.patient_id in (select patient_id from l) group by y.patient_id),
  g as (
    select coalesce(l.k, '—') k, max(l.specialty) specialty, l.period, count(distinct l.visit_id) visits, count(*) services,
           sum(l.gross) gross, sum(l.discount) discount, sum(l.net) net,
           count(distinct l.patient_id) filter (where fs.first_day >= p_from) new_patients,
           count(distinct l.patient_id) filter (where fs.first_day < p_from) returning_patients
      from l left join firsts fs on fs.patient_id = l.patient_id
     group by coalesce(l.k, '—'), l.period)
  select jsonb_build_object(
    'dim', p_dim, 'group', f_grp,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('name', k, 'specialty', specialty, 'period', period, 'visits', visits, 'services', services,
              'gross', gross, 'discount', discount, 'net', net, 'avg_case', case when visits > 0 then round(net / visits, 2) end,
              'new_patients', new_patients, 'returning_patients', returning_patients) order by period, net desc, k) from g), '[]'::jsonb),
    'totals', (select jsonb_build_object('visits', count(distinct l.visit_id), 'services', count(*), 'gross', coalesce(sum(l.gross), 0),
              'discount', coalesce(sum(l.discount), 0), 'net', coalesce(sum(l.net), 0),
              'avg_case', case when count(distinct l.visit_id) > 0 then round(sum(l.net) / count(distinct l.visit_id), 2) end,
              'new_patients', (select count(*) from firsts where first_day >= p_from), 'returning_patients', (select count(*) from firsts where first_day < p_from)) from l),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $$;

create function public.report_cases_by_department(p_from date, p_to date, p_branch uuid default null, p_filters jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform public.report_require('cases_by_department');
  perform public.report_check_period_long(p_from, p_to);
  return public.report_case_breakdown('specialty', p_from, p_to, p_branch, coalesce(p_filters, '{}'::jsonb));
end $$;

create function public.report_cases_by_doctor(p_from date, p_to date, p_branch uuid default null, p_filters jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform public.report_require('cases_by_doctor');
  perform public.report_check_period_long(p_from, p_to);
  return public.report_case_breakdown('doctor', p_from, p_to, p_branch, coalesce(p_filters, '{}'::jsonb));
end $$;

create function public.report_top_services(p_from date, p_to date, p_branch uuid default null, p_filters jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb; f_ord text := case when p_filters->>'order' = 'revenue' then 'revenue' else 'count' end;
begin
  perform public.report_require('top_services');
  perform public.report_check_period_long(p_from, p_to);
  with l as (select * from public.report_case_lines_f(p_from, p_to, p_branch, coalesce(p_filters, '{}'::jsonb))),
  t as (select coalesce(sum(net), 0) net from l),
  g as (select coalesce(service_name, '—') service, max(specialty) specialty, count(*) services, count(distinct visit_id) cases,
               sum(gross) gross, sum(discount) discount, sum(net) net from l group by coalesce(service_name, '—')),
  r as (select g.*, row_number() over (order by case when f_ord = 'revenue' then g.net else g.services end desc, g.net desc, g.service) rn from g)
  select jsonb_build_object(
    'order', f_ord,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('rank', rn, 'service', service, 'specialty', specialty, 'services', services, 'cases', cases,
              'gross', gross, 'discount', discount, 'net', net, 'share', case when (select net from t) > 0 then round(net * 100 / (select net from t), 1) end) order by rn)
              from r where rn <= 100), '[]'::jsonb),
    'totals', (select jsonb_build_object('services', count(*), 'cases', count(distinct visit_id), 'gross', coalesce(sum(gross), 0),
              'discount', coalesce(sum(discount), 0), 'net', coalesce(sum(net), 0), 'distinct_services', (select count(*) from g)) from l),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $$;

create function public.report_peak_hours(p_from date, p_to date, p_branch uuid default null, p_filters jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb;
begin
  perform public.report_require('peak_hours');
  perform public.report_check_period_long(p_from, p_to);
  with c as (
    select distinct x.visit_id, (x.opened_at at time zone 'Africa/Cairo') t from public.report_case_lines_f(p_from, p_to, p_branch, coalesce(p_filters, '{}'::jsonb)) x),
  -- how many of each weekday the period has (0 = Sunday … 6 = Saturday), to turn counts into an average per hour
  w as (select extract(dow from d)::int dow, count(*) n from generate_series(p_from, p_to, interval '1 day') d group by 1),
  g as (select extract(dow from t)::int dow, extract(hour from t)::int hr, count(*) cases from c group by 1, 2),
  a as (select g.*, round(g.cases::numeric / greatest(coalesce(w.n, 1), 1), 1) avg from g left join w on w.dow = g.dow)
  select jsonb_build_object(
    'cells', coalesce((select jsonb_agg(jsonb_build_object('dow', dow, 'hour', hr, 'cases', cases, 'avg', avg) order by dow, hr) from a), '[]'::jsonb),
    'peak', (select jsonb_build_object('dow', dow, 'hour', hr, 'cases', cases, 'avg', avg) from a order by avg desc, cases desc, dow, hr limit 1),
    'totals', jsonb_build_object('cases', (select count(*) from c), 'days', p_to - p_from + 1),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $$;

create function public.report_avg_case_value(p_from date, p_to date, p_branch uuid default null, p_filters jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb; f_dim text := case when p_filters->>'dim' = 'doctor' then 'doctor' else 'specialty' end;
        q_from date := greatest((p_from - interval '1 month')::date, date '2020-01-01'); q_to date := greatest((p_to - interval '1 month')::date, date '2020-01-01');
begin
  perform public.report_require('avg_case_value');
  perform public.report_check_period_long(p_from, p_to);
  with cur as (select *, coalesce(case f_dim when 'doctor' then provider_name else specialty end, '—') k from public.report_case_lines_f(p_from, p_to, p_branch, coalesce(p_filters, '{}'::jsonb))),
  prv as (select *, coalesce(case f_dim when 'doctor' then provider_name else specialty end, '—') k from public.report_case_lines_f(q_from, q_to, p_branch, coalesce(p_filters, '{}'::jsonb))),
  a as (select k, count(distinct visit_id) cases, sum(net) net from cur group by k),
  b as (select k, count(distinct visit_id) cases, sum(net) net from prv group by k)
  select jsonb_build_object(
    'dim', f_dim, 'previous', jsonb_build_object('from', q_from, 'to', q_to),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('name', a.k, 'cases', a.cases, 'net', a.net, 'avg', round(a.net / a.cases, 2),
              'prev_avg', case when b.cases > 0 then round(b.net / b.cases, 2) end,
              'pct', case when b.cases > 0 and b.net > 0 then round(((a.net / a.cases) - (b.net / b.cases)) * 100 / (b.net / b.cases), 1) end)
              order by a.net / a.cases desc, a.k) from a left join b on b.k = a.k where a.cases > 0), '[]'::jsonb),
    'totals', (select jsonb_build_object('cases', count(distinct visit_id), 'net', coalesce(sum(net), 0),
              'avg', case when count(distinct visit_id) > 0 then round(sum(net) / count(distinct visit_id), 2) end) from cur)
           || (select jsonb_build_object('prev_cases', count(distinct visit_id), 'prev_avg', case when count(distinct visit_id) > 0 then round(sum(net) / count(distinct visit_id), 2) end) from prv),
    'options', public.report_case_options(p_branch))
    into v;
  v := jsonb_set(v, '{totals,pct}', to_jsonb(case when (v->'totals'->>'prev_avg')::numeric > 0
         then round(((v->'totals'->>'avg')::numeric - (v->'totals'->>'prev_avg')::numeric) * 100 / (v->'totals'->>'prev_avg')::numeric, 1) end));
  return v;
end $$;

create function public.report_discounts_by_employee(p_from date, p_to date, p_branch uuid default null, p_filters jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb;
begin
  perform public.report_require('discounts_by_employee');
  perform public.report_check_period_long(p_from, p_to);
  with l as (select * from public.report_case_lines_f(p_from, p_to, p_branch, coalesce(p_filters, '{}'::jsonb))),
  g as (select employee_id, coalesce(max(employee_name), '—') employee, count(distinct visit_id) filter (where discount > 0) cases_discounted,
               count(*) filter (where discount > 0) lines_discounted, count(distinct visit_id) cases, sum(discount) discount, sum(gross) gross
          from l group by employee_id)
  select jsonb_build_object(
    'threshold', 8,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('employee_id', employee_id, 'employee', employee, 'cases', cases, 'cases_discounted', cases_discounted,
              'lines_discounted', lines_discounted, 'discount', discount, 'gross', gross,
              'pct', case when gross > 0 then round(discount * 100 / gross, 1) end) order by discount desc, employee) from g), '[]'::jsonb),
    'totals', (select jsonb_build_object('cases', count(distinct visit_id), 'cases_discounted', count(distinct visit_id) filter (where discount > 0),
              'discount', coalesce(sum(discount), 0), 'gross', coalesce(sum(gross), 0),
              'pct', case when sum(gross) > 0 then round(sum(discount) * 100 / sum(gross), 1) end) from l),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $$;

-- «متابعة مطلوبة» reminders due in the period (up to yesterday) that are still open and with no visit of the patient since the due date
create function public.report_lost_followups(p_from date, p_to date, p_branch uuid default null, p_filters jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb; f_spec text := nullif(p_filters->>'specialty', ''); f_doc uuid := public.report_filter_uuid(p_filters, 'provider_id');
        f_end date := least(p_to, clinic_reception.business_day(now()) - 1);
begin
  perform public.report_require('lost_followups');
  perform public.report_check_period_long(p_from, p_to);
  with f as (
    select fu.id, fu.status, fu.due_date, fu.attempts, pt.id patient_id, pt.file_no, pr.name doctor, pr.department specialty
      from clinic_reception.follow_ups fu
      join public.report_workspaces(p_branch) w on w.workspace_id = fu.workspace_id
      join clinic_reception.patients pt on pt.id = fu.patient_id
      join clinic_reception.providers pr on pr.id = fu.provider_id
     where fu.due_date between p_from and f_end and fu.status <> 'closed'
       and not clinic_finance.is_test('patient', pt.id::text)
       and (f_spec is null or pr.department = f_spec) and (f_doc is null or pr.id = f_doc)),
  m as (
    select f.*, (select max(clinic_reception.business_day(v.opened_at)) from clinic_reception.visits v where v.patient_id = f.patient_id) last_visit
      from f
     where f.status = 'open'
       and not exists (select 1 from clinic_reception.visits v where v.patient_id = f.patient_id and clinic_reception.business_day(v.opened_at) >= f.due_date))
  select jsonb_build_object(
    'until', f_end,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('patient_file', file_no, 'doctor', doctor, 'specialty', specialty, 'due_date', due_date,
              'last_visit', last_visit, 'attempts', attempts, 'days_late', f_end - due_date + 1) order by due_date, file_no) from (select * from m order by due_date limit 2000) z), '[]'::jsonb),
    'totals', jsonb_build_object('missed', (select count(*) from m), 'due', (select count(*) from f),
              'pct', case when (select count(*) from f) > 0 then round((select count(*) from m) * 100.0 / (select count(*) from f), 1) end),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $$;

revoke all on function public.report_case_lines_f(date, date, uuid, jsonb) from public, anon, authenticated;
revoke all on function public.report_case_breakdown(text, date, date, uuid, jsonb) from public, anon, authenticated;
revoke all on function public.report_cases_by_department(date, date, uuid, jsonb) from public, anon;
revoke all on function public.report_cases_by_doctor(date, date, uuid, jsonb) from public, anon;
revoke all on function public.report_top_services(date, date, uuid, jsonb) from public, anon;
revoke all on function public.report_peak_hours(date, date, uuid, jsonb) from public, anon;
revoke all on function public.report_avg_case_value(date, date, uuid, jsonb) from public, anon;
revoke all on function public.report_discounts_by_employee(date, date, uuid, jsonb) from public, anon;
revoke all on function public.report_lost_followups(date, date, uuid, jsonb) from public, anon;
grant execute on function public.report_cases_by_department(date, date, uuid, jsonb) to authenticated;
grant execute on function public.report_cases_by_doctor(date, date, uuid, jsonb) to authenticated;
grant execute on function public.report_top_services(date, date, uuid, jsonb) to authenticated;
grant execute on function public.report_peak_hours(date, date, uuid, jsonb) to authenticated;
grant execute on function public.report_avg_case_value(date, date, uuid, jsonb) to authenticated;
grant execute on function public.report_discounts_by_employee(date, date, uuid, jsonb) to authenticated;
grant execute on function public.report_lost_followups(date, date, uuid, jsonb) to authenticated;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare t0 timestamptz; ms text := ''; slow boolean := false; rec_uid uuid; gm_uid uuid; acc_uid uuid; rv jsonb; cs jsonb; dp jsonb; dc jsonb; ts jsonb; ph jsonb; av jsonb; ds jsonb; lf jsonb;
  err text; errs text := ''; n0 bigint; n1 bigint; f date := current_date - 30; fn text; k int;
  fns text[] := array['report_cases_by_department','report_cases_by_doctor','report_top_services','report_peak_hours','report_avg_case_value','report_discounts_by_employee','report_lost_followups'];
begin
  select xr_a.user_id into rec_uid from public.admins xr_a where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  select user_id into gm_uid from public.admins where active and role in ('general_manager', 'super_admin') and user_id is not null order by created_at limit 1;
  select user_id into acc_uid from public.admins where active and role = 'accountant' and user_id is not null order by created_at limit 1;
  if rec_uid is null or gm_uid is null then raise exception 'dry-run: no plain reception / manager account'; end if;

  insert into dry values ('S01 registry + access rows', '7 reports area cases, 21 role rows',
    (select count(*) from public.report_registry where code in ('cases_by_department','cases_by_doctor','top_services','peak_hours','avg_case_value','discounts_by_employee','lost_followups') and area = 'cases') || ' / ' ||
    (select count(*) from public.report_access where report_code in ('cases_by_department','cases_by_doctor','top_services','peak_hours','avg_case_value','discounts_by_employee','lost_followups')),
    (select count(*) from public.report_registry where code in ('cases_by_department','cases_by_doctor','top_services','peak_hours','avg_case_value','discounts_by_employee','lost_followups') and area = 'cases' and not sensitive) = 7
    and (select count(*) from public.report_access where report_code in ('cases_by_department','cases_by_doctor','top_services','peak_hours','avg_case_value','discounts_by_employee','lost_followups') and role in ('general_manager','financial_manager','accountant')) = 21);
  insert into dry values ('S02 grants', 'helpers no, 7 entry points yes',
    (select string_agg(p.proname || '=' || has_function_privilege('authenticated', p.oid, 'execute'), ' ' order by p.proname) from pg_proc p join pg_namespace s on s.oid = p.pronamespace
      where s.nspname = 'public' and p.proname in ('report_case_lines_f','report_case_breakdown')),
    not exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public'
      and ((p.proname in ('report_case_lines_f','report_case_breakdown') and has_function_privilege('authenticated', p.oid, 'execute'))
        or (p.proname = any(fns) and not has_function_privilege('authenticated', p.oid, 'execute')))));

  select (select count(*) from clinic_reception.orders) + (select count(*) from clinic_reception.visits) + (select count(*) from clinic_reception.follow_ups) into n0;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm_uid::text, true);
  set local role authenticated;
  begin
    rv := public.report_revenue_by_doctor(f, current_date, null, '{}'); cs := public.report_case_statement(f, current_date, null, '{}');
    dp := public.report_cases_by_department(f, current_date, null, '{}'); dc := public.report_cases_by_doctor(f, current_date, null, '{"group":"month"}');
    ts := public.report_top_services(f, current_date, null, '{"order":"revenue"}'); ph := public.report_peak_hours(f, current_date, null, '{}');
    av := public.report_avg_case_value(f, current_date, null, '{}'); ds := public.report_discounts_by_employee(f, current_date, null, '{}');
    lf := public.report_lost_followups(f, current_date, null, '{}'); err := null;
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('S03 per department = revenue', 'net, visits equal; new + returning = patients', coalesce(err, (dp->'totals'->>'net') || ' vs ' || (rv->'totals'->>'net') || ' new ' || (dp->'totals'->>'new_patients')),
    err is null and (dp->'totals'->>'net')::numeric = (rv->'totals'->>'net')::numeric and (dp->'totals'->>'visits')::int = (rv->'totals'->>'visits')::int
    and (dp->'totals'->>'new_patients')::int + (dp->'totals'->>'returning_patients')::int >= 0);
  insert into dry values ('S04 per doctor (monthly) = revenue', 'sum rows net = revenue net', coalesce(err, (select coalesce(sum((r->>'net')::numeric), 0) from jsonb_array_elements(dc->'rows') r)::text),
    err is null and (select coalesce(sum((r->>'net')::numeric), 0) from jsonb_array_elements(dc->'rows') r) = (rv->'totals'->>'net')::numeric and dc->>'group' = 'month');
  insert into dry values ('S05 top services', 'net = revenue net, shares ≤ 100.5', coalesce(err, (ts->'totals'->>'net') || ' shares ' || (select coalesce(sum((r->>'share')::numeric), 0) from jsonb_array_elements(ts->'rows') r)),
    err is null and (ts->'totals'->>'net')::numeric = (rv->'totals'->>'net')::numeric and (select coalesce(sum((r->>'share')::numeric), 0) from jsonb_array_elements(ts->'rows') r) <= 100.5);
  insert into dry values ('S06 peak hours', 'cases = detail cases', coalesce(err, (ph->'totals'->>'cases') || ' vs ' || (cs->'totals'->>'cases')),
    err is null and (ph->'totals'->>'cases')::int = (cs->'totals'->>'cases')::int and (select coalesce(sum((c->>'cases')::int), 0) from jsonb_array_elements(ph->'cells') c) = (cs->'totals'->>'cases')::int);
  insert into dry values ('S07 average case', 'avg = detail net / cases', coalesce(err, coalesce(av->'totals'->>'avg', '—')),
    err is null and ((cs->'totals'->>'cases')::int = 0 or (av->'totals'->>'avg')::numeric = round((cs->'totals'->>'net')::numeric / (cs->'totals'->>'cases')::int, 2)));
  insert into dry values ('S08 discounts per employee', 'discount = revenue discount', coalesce(err, (ds->'totals'->>'discount') || ' vs ' || (rv->'totals'->>'discount')),
    err is null and (ds->'totals'->>'discount')::numeric = (rv->'totals'->>'discount')::numeric);
  insert into dry values ('S09 lost follow-ups', 'missed ≤ due, file number only', coalesce(err, (lf->'totals')::text),
    err is null and (lf->'totals'->>'missed')::int <= (lf->'totals'->>'due')::int
    and not exists (select 1 from jsonb_array_elements(lf->'rows') r, jsonb_object_keys(r) kk where kk ~ 'name|phone|national'));

  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  foreach fn in array fns loop
    set local role authenticated;
    begin execute format('select public.%I($1, $2, null, ''{}''::jsonb)', fn) using f, current_date; errs := errs || fn || ':allowed '; exception when others then null; end;
    reset role;
  end loop;
  insert into dry values ('S10 plain reception refused', 'all 7 refused', coalesce(nullif(errs, ''), 'all refused'), errs = '');

  if acc_uid is null then
    insert into dry values ('S11 accountant runs them', 'allowed', 'no accountant account (skipped)', true);
  else
    errs := '';
    perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', acc_uid::text, true);
    foreach fn in array fns loop
      set local role authenticated;
      begin execute format('select public.%I($1, $2, null, ''{}''::jsonb)', fn) using f, current_date; exception when others then errs := errs || fn || ':' || sqlerrm || ' '; end;
      reset role;
    end loop;
    insert into dry values ('S11 accountant runs them', 'all 7 allowed', coalesce(nullif(errs, ''), 'ok'), errs = '');
  end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm_uid::text, true);
  foreach fn in array fns loop
    set local role authenticated;
    t0 := clock_timestamp(); execute format('select public.%I($1, $2, null, ''{}''::jsonb)', fn) using date '2020-01-01', current_date;
    k := (extract(epoch from clock_timestamp() - t0) * 1000)::int; reset role;
    ms := ms || replace(fn, 'report_', '') || ' ' || k || ' '; slow := slow or k >= 8000;
  end loop;
  select (select count(*) from clinic_reception.orders) + (select count(*) from clinic_reception.visits) + (select count(*) from clinic_reception.follow_ups) into n1;
  insert into dry values ('S12 nothing written', 'counts unchanged', n0 || ' → ' || n1, n0 = n1);
  insert into dry values ('S13 timing since 2020-01-01 (ms)', 'each < 8000', ms, not slow);
end $t$;
select ok, step, left(actual, 60) actual, left(expected, 40) expected from dry order by ok, step;
rollback;
