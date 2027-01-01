-- «بيان الحالات» + «توزيع الإيرادات» — phase 2 (owner 2026-12-17: «موافق على الشكل، ابدأ التنفيذ», mockup PR #1539 head 7fa34e6).
-- Seven more read-only reports for the «بيان الحالات» section (phase 1 = 20261217100000):
--   cases_by_department   «حالات كل قسم»            visits, services, gross, discount, net, average case, new vs returning patients — total / daily / monthly
--   cases_by_doctor       «حالات كل طبيب»           the same per doctor
--   top_services          «الخدمات الأكثر طلبًا»     per service: count, cases, gross, discount, net, share — by count or by revenue
--   peak_hours            «ساعات الذروة»            cases per weekday × hour (visit opened, Cairo time) and the average per hour
--   avg_case_value        «متوسط قيمة الحالة»       net per case, per department or doctor, against the same days of the previous month
--   discounts_by_employee «الخصومات حسب الموظف»     cases with a discount, discount amount and % of gross per employee
--   lost_followups        «عملاء لم يعودوا للمتابعة» open «متابعة مطلوبة» reminders due in the period with no visit since (file number only)
-- All built on public.report_case_lines (phase 1) → public.report_orders: the 04:00 work day and the test-patient exclusion are inherited;
-- lost_followups reads clinic_reception.follow_ups and excludes test patients itself. Access: report_require(<code>) + report_access rows for
-- general_manager, financial_manager, accountant (super admin always). READ-ONLY: no table is written. Nothing removed; no existing function changed.
-- Rollback: supabase/rollbacks/20261217110000_case_statement_phase2.rollback.sql
-- Live dry-run (rolled back): tests/case-statement-phase2-live-rollback.sql
begin;
set local lock_timeout = '5s';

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

commit;
