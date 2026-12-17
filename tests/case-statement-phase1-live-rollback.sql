-- Live dry-run of 20261217100000_case_statement_phase1.sql («بيان الحالات» phase 1: three read-only reports + the filter lists).
-- ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. NO FIXTURE: the reports only read, so they run on the live data and are
-- cross-checked against the existing report_revenue_by_doctor (same base, public.report_orders) for the same period. Output: ONE table,
-- ids / counts only, FAILURES FIRST, ok is the first column, 'actual' cut at 60 characters. Calls run AS the real role (set local role authenticated + jwt sub).
--   S01 registry + access rows   S02 helpers not executable by the app role, the 4 entry points are
--   S03 manager: detail 30 days = revenue_by_doctor net / gross / discount   S04 detail rows ≤ 3000, file number only (no name / phone keys)
--   S05 per employee: rows add up, = revenue net; monthly grouping   S06 month compare: net_cur = revenue net, previous = one month back; year mode
--   S07 filters list (3 lists); department filter = revenue_by_doctor with the same department
--   S08 «منذ البداية» (2020-01-01) runs, 2019-12-31 refused   S09 an accountant runs the detail (or «no accountant account»)
--   S10 a plain reception account → refused on all 4   S11 nothing written (orders / payments / visits counts)
--   S12 timing since 2020-01-01: detail / per employee / compare, ms (must stay under 8 s each)
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
do $$ begin
  if to_regprocedure('public.report_require(text)') is null or to_regprocedure('public.report_allowed(text)') is null
     or to_regprocedure('public.report_orders(date,date,uuid)') is null or to_regprocedure('public.report_workspaces(uuid)') is null
     or to_regclass('public.report_registry') is null or to_regclass('public.report_access') is null then
    raise exception 'مكونات التقارير مش موجودة';
  end if;
  if to_regprocedure('public.report_case_statement(date,date,uuid,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into public.report_registry(code, title, area, sort, sensitive) values
  ('case_statement',    'بيان الحالات التفصيلي',   'cases', 400, false),
  ('cases_by_employee', 'حالات وإيرادات كل موظف',  'cases', 410, false),
  ('cases_compare',     'مقارنة شهرية / سنوية',    'cases', 420, false);
insert into public.report_access(report_code, role)
select c, r from (values ('case_statement'), ('cases_by_employee'), ('cases_compare')) a(c)
 cross join (values ('general_manager'), ('financial_manager'), ('accountant')) b(r);

-- the period for these reports: any span from 2020-01-01 («منذ البداية») — internal, not granted
create function public.report_check_period_long(p_from date, p_to date) returns void
language plpgsql immutable set search_path = pg_catalog, public as $$
begin
  if p_from is null or p_to is null or p_from > p_to or p_from < date '2020-01-01' or p_to > date '2100-01-01' then
    raise exception 'راجع الفترة';
  end if;
end $$;

-- a uuid from the filters, or null for anything that is not one — internal
create function public.report_filter_uuid(p_filters jsonb, p_key text) returns uuid
language sql immutable set search_path = pg_catalog, public as $$
  select case when coalesce(p_filters->>p_key, '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (p_filters->>p_key)::uuid end
$$;

-- one completed service line with who added it, who pays and how it was paid — internal, not granted
create function public.report_case_lines(p_from date, p_to date, p_branch uuid)
returns table(order_id uuid, branch_name text, day date, visit_id uuid, patient_file text, service_name text, specialty text,
              provider_id uuid, provider_name text, employee_id uuid, employee_name text, done_at timestamptz,
              gross numeric, discount numeric, net numeric, payer numeric, payer_kind text, pay_method text)
language sql stable security definer set search_path = pg_catalog, public as $$
  select x.order_id, x.branch_name, x.day, x.visit_id, x.patient_file, x.service_name, x.specialty, x.provider_id, x.provider_name,
         o.created_by, a.name, coalesce(o.completed_at, o.created_at), x.gross, x.discount, x.net, x.payer,
         case when x.payer > 0 then case when en.kind in ('discount', 'referral') then 'contract' else 'insurance' end
              when x.package_covered then 'package' else 'cash' end,
         pm.methods
    from public.report_orders(p_from, p_to, p_branch) x
    join clinic_reception.orders o on o.id = x.order_id
    left join public.admins a on a.id = o.created_by
    left join clinic_reception.invoices i on i.order_id = x.order_id
    left join clinic_reception.claims cl on cl.invoice_id = i.id
    left join clinic_reception.entities en on en.id = cl.entity_id
    left join lateral (select string_agg(distinct p.method, ',' order by p.method) methods
                         from clinic_reception.allocations al join clinic_reception.payments p on p.id = al.payment_id
                        where al.invoice_id = i.id) pm on true
$$;

-- department / doctor / employee lists for the filter bar — internal
create function public.report_case_options(p_branch uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object(
    'specialties', coalesce((select jsonb_agg(d order by d) from (select distinct s.department d from clinic_reception.services s
                     join public.report_workspaces(p_branch) w on w.workspace_id = s.workspace_id where s.department is not null and s.department <> '') z), '[]'::jsonb),
    'doctors', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name) order by p.name) from clinic_reception.providers p
                 join public.report_workspaces(p_branch) w on w.workspace_id = p.workspace_id where p.active), '[]'::jsonb),
    'employees', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'name', e.name) order by e.name) from public.admins e
                   where exists (select 1 from clinic_reception.orders o join public.report_workspaces(p_branch) w on w.workspace_id = o.workspace_id
                                  where o.created_by = e.id)), '[]'::jsonb))
$$;

create function public.report_case_filters(p_branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if not (public.report_allowed('case_statement') or public.report_allowed('cases_by_employee') or public.report_allowed('cases_compare')
          or public.report_allowed('revenue_by_doctor')) then
    raise exception 'ليس لديك صلاحية لهذا التقرير';
  end if;
  return public.report_case_options(p_branch);
end $$;

create function public.report_case_statement(p_from date, p_to date, p_branch uuid default null, p_filters jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb; f_spec text := nullif(p_filters->>'specialty', ''); f_doc uuid := public.report_filter_uuid(p_filters, 'provider_id');
        f_emp uuid := public.report_filter_uuid(p_filters, 'employee_id');
begin
  perform public.report_require('case_statement');
  perform public.report_check_period_long(p_from, p_to);
  with l as (
    select * from public.report_case_lines(p_from, p_to, p_branch) x
     where (f_spec is null or x.specialty = f_spec) and (f_doc is null or x.provider_id = f_doc) and (f_emp is null or x.employee_id = f_emp)),
  r as (select * from l order by done_at desc, order_id limit 3000)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(jsonb_build_object('day', day, 'at', done_at, 'patient_file', patient_file, 'service', service_name,
              'specialty', specialty, 'doctor', provider_name, 'employee', coalesce(employee_name, '—'), 'gross', gross, 'discount', discount,
              'net', net, 'pay_method', pay_method, 'payer_kind', payer_kind, 'branch', branch_name) order by done_at desc, order_id) from r), '[]'::jsonb),
    'totals', (select jsonb_build_object('cases', count(distinct visit_id), 'services', count(*), 'gross', coalesce(sum(gross), 0),
              'discount', coalesce(sum(discount), 0), 'net', coalesce(sum(net), 0)) from l),
    'shown', (select count(*) from r),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $$;

create function public.report_cases_by_employee(p_from date, p_to date, p_branch uuid default null, p_filters jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb; f_spec text := nullif(p_filters->>'specialty', ''); f_doc uuid := public.report_filter_uuid(p_filters, 'provider_id');
        f_emp uuid := public.report_filter_uuid(p_filters, 'employee_id');
        f_grp text := case when p_filters->>'group' in ('day', 'month') then p_filters->>'group' else 'total' end;
begin
  perform public.report_require('cases_by_employee');
  perform public.report_check_period_long(p_from, p_to);
  with l as (
    select x.*, case f_grp when 'day' then x.day::text when 'month' then to_char(x.day, 'YYYY-MM') end period
      from public.report_case_lines(p_from, p_to, p_branch) x
     where (f_spec is null or x.specialty = f_spec) and (f_doc is null or x.provider_id = f_doc) and (f_emp is null or x.employee_id = f_emp)),
  g as (
    select employee_id, coalesce(max(employee_name), '—') employee, period, count(distinct visit_id) cases, count(*) services,
           sum(gross) gross, sum(discount) discount, sum(net) net
      from l group by employee_id, period)
  select jsonb_build_object(
    'group', f_grp,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('employee_id', employee_id, 'employee', employee, 'period', period, 'cases', cases,
              'services', services, 'gross', gross, 'discount', discount, 'net', net,
              'discount_pct', case when gross > 0 then round(discount * 100 / gross, 1) end) order by period, net desc) from g), '[]'::jsonb),
    'totals', (select jsonb_build_object('cases', count(distinct visit_id), 'services', count(*), 'gross', coalesce(sum(gross), 0),
              'discount', coalesce(sum(discount), 0), 'net', coalesce(sum(net), 0),
              'discount_pct', case when sum(gross) > 0 then round(sum(discount) * 100 / sum(gross), 1) end) from l),
    'options', public.report_case_options(p_branch))
    into v;
  return v;
end $$;

create function public.report_cases_compare(p_from date, p_to date, p_branch uuid default null, p_filters jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb; f_spec text := nullif(p_filters->>'specialty', ''); f_doc uuid := public.report_filter_uuid(p_filters, 'provider_id');
        f_emp uuid := public.report_filter_uuid(p_filters, 'employee_id');
        f_mode text := case when p_filters->>'mode' = 'year' then 'year' else 'month' end;
        f_dim text := case when p_filters->>'dim' = 'doctor' then 'doctor' else 'specialty' end;
        q_from date; q_to date;
begin
  perform public.report_require('cases_compare');
  perform public.report_check_period_long(p_from, p_to);
  q_from := (p_from - case f_mode when 'year' then interval '1 year' else interval '1 month' end)::date;
  q_to   := (p_to   - case f_mode when 'year' then interval '1 year' else interval '1 month' end)::date;
  if q_from < date '2020-01-01' then q_from := date '2020-01-01'; end if;
  if q_to < q_from then q_to := q_from; end if;
  with cur as (
    select coalesce(case f_dim when 'doctor' then x.provider_name else x.specialty end, '—') k, x.visit_id, x.net
      from public.report_case_lines(p_from, p_to, p_branch) x
     where (f_spec is null or x.specialty = f_spec) and (f_doc is null or x.provider_id = f_doc) and (f_emp is null or x.employee_id = f_emp)),
  prv as (
    select coalesce(case f_dim when 'doctor' then x.provider_name else x.specialty end, '—') k, x.visit_id, x.net
      from public.report_case_lines(q_from, q_to, p_branch) x
     where (f_spec is null or x.specialty = f_spec) and (f_doc is null or x.provider_id = f_doc) and (f_emp is null or x.employee_id = f_emp)),
  a as (select k, count(distinct visit_id) c, sum(net) n from cur group by k),
  b as (select k, count(distinct visit_id) c, sum(net) n from prv group by k),
  j as (select coalesce(a.k, b.k) k, coalesce(a.c, 0) c1, coalesce(b.c, 0) c0, coalesce(a.n, 0) n1, coalesce(b.n, 0) n0 from a full join b on a.k = b.k)
  select jsonb_build_object(
    'mode', f_mode, 'dim', f_dim, 'previous', jsonb_build_object('from', q_from, 'to', q_to),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('name', k, 'cases_cur', c1, 'cases_prev', c0,
              'cases_pct', case when c0 > 0 then round((c1 - c0) * 100.0 / c0, 1) end, 'net_cur', n1, 'net_prev', n0,
              'net_pct', case when n0 > 0 then round((n1 - n0) * 100 / n0, 1) end) order by n1 desc, k) from j), '[]'::jsonb),
    'totals', (select jsonb_build_object('cases_cur', (select count(distinct visit_id) from cur), 'cases_prev', (select count(distinct visit_id) from prv),
              'net_cur', (select coalesce(sum(net), 0) from cur), 'net_prev', (select coalesce(sum(net), 0) from prv))),
    'options', public.report_case_options(p_branch))
    into v;
  v := jsonb_set(v, '{totals}', (v->'totals') || jsonb_build_object(
         'cases_pct', case when (v->'totals'->>'cases_prev')::numeric > 0 then round(((v->'totals'->>'cases_cur')::numeric - (v->'totals'->>'cases_prev')::numeric) * 100 / (v->'totals'->>'cases_prev')::numeric, 1) end,
         'net_pct', case when (v->'totals'->>'net_prev')::numeric > 0 then round(((v->'totals'->>'net_cur')::numeric - (v->'totals'->>'net_prev')::numeric) * 100 / (v->'totals'->>'net_prev')::numeric, 1) end));
  return v;
end $$;

revoke all on function public.report_check_period_long(date, date) from public, anon, authenticated;
revoke all on function public.report_filter_uuid(jsonb, text) from public, anon, authenticated;
revoke all on function public.report_case_lines(date, date, uuid) from public, anon, authenticated;
revoke all on function public.report_case_options(uuid) from public, anon, authenticated;
revoke all on function public.report_case_filters(uuid) from public, anon;
revoke all on function public.report_case_statement(date, date, uuid, jsonb) from public, anon;
revoke all on function public.report_cases_by_employee(date, date, uuid, jsonb) from public, anon;
revoke all on function public.report_cases_compare(date, date, uuid, jsonb) from public, anon;
grant execute on function public.report_case_filters(uuid) to authenticated;
grant execute on function public.report_case_statement(date, date, uuid, jsonb) to authenticated;
grant execute on function public.report_cases_by_employee(date, date, uuid, jsonb) to authenticated;
grant execute on function public.report_cases_compare(date, date, uuid, jsonb) to authenticated;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare t0 timestamptz; ms1 int; ms2 int; ms3 int; rec_uid uuid; gm_uid uuid; acc_uid uuid; d jsonb; e jsonb; c jsonb; rv jsonb; fl jsonb; d2 jsonb; rv2 jsonb;
  err text; err2 text; errs text := ''; n0 bigint; n1 bigint; f date := current_date - 30; spec text;
begin
  select xr_a.user_id into rec_uid from public.admins xr_a where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  select user_id into gm_uid from public.admins where active and role in ('general_manager', 'super_admin') and user_id is not null order by created_at limit 1;
  select user_id into acc_uid from public.admins where active and role = 'accountant' and user_id is not null order by created_at limit 1;
  if rec_uid is null or gm_uid is null then raise exception 'dry-run: no plain reception / manager account'; end if;

  insert into dry values ('S01 registry + access rows', '3 reports area cases, 9 role rows',
    (select count(*) from public.report_registry where code in ('case_statement','cases_by_employee','cases_compare') and area = 'cases' and not sensitive) || ' / ' ||
    (select count(*) from public.report_access where report_code in ('case_statement','cases_by_employee','cases_compare')),
    (select count(*) from public.report_registry where code in ('case_statement','cases_by_employee','cases_compare') and area = 'cases' and not sensitive) = 3
    and (select count(*) from public.report_access where report_code in ('case_statement','cases_by_employee','cases_compare') and role in ('general_manager','financial_manager','accountant')) = 9);
  insert into dry values ('S02 grants', 'helpers no, entry points yes',
    (select string_agg(p.proname || '=' || has_function_privilege('authenticated', p.oid, 'execute'), ' ' order by p.proname) from pg_proc p join pg_namespace s on s.oid = p.pronamespace
      where s.nspname = 'public' and p.proname in ('report_case_lines','report_case_options','report_check_period_long','report_filter_uuid','report_case_filters','report_case_statement','report_cases_by_employee','report_cases_compare')),
    not exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public'
      and ((p.proname in ('report_case_lines','report_case_options','report_check_period_long','report_filter_uuid') and has_function_privilege('authenticated', p.oid, 'execute'))
        or (p.proname in ('report_case_filters','report_case_statement','report_cases_by_employee','report_cases_compare') and not has_function_privilege('authenticated', p.oid, 'execute')))));

  select (select count(*) from clinic_reception.orders) + (select count(*) from clinic_reception.payments) + (select count(*) from clinic_reception.visits) into n0;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm_uid::text, true);
  set local role authenticated;
  begin
    d := public.report_case_statement(f, current_date, null, '{}'); rv := public.report_revenue_by_doctor(f, current_date, null, '{}');
    e := public.report_cases_by_employee(f, current_date, null, '{}'); c := public.report_cases_compare(f, current_date, null, '{}');
    fl := public.report_case_filters(null); err := null;
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('S03 detail = revenue_by_doctor (30 days)', 'net / gross / discount equal', coalesce(err, (d->'totals'->>'net') || ' vs ' || (rv->'totals'->>'net')),
    err is null and (d->'totals'->>'net')::numeric = (rv->'totals'->>'net')::numeric and (d->'totals'->>'gross')::numeric = (rv->'totals'->>'gross')::numeric
    and (d->'totals'->>'discount')::numeric = (rv->'totals'->>'discount')::numeric and (d->'totals'->>'cases')::int = (rv->'totals'->>'visits')::int);
  insert into dry values ('S04 rows ≤ 3000, file number only', 'no name / phone keys', coalesce(err, 'rows=' || jsonb_array_length(d->'rows') || ' shown=' || (d->>'shown')),
    err is null and jsonb_array_length(d->'rows') <= 3000 and jsonb_array_length(d->'rows') = (d->>'shown')::int
    and not exists (select 1 from jsonb_array_elements(d->'rows') r, jsonb_object_keys(r) k where k ~ 'name|phone|national'));
  insert into dry values ('S05 per employee adds up', 'sum rows = totals = revenue net', coalesce(err, (e->'totals'->>'net') || ' / ' || (select coalesce(sum((r->>'net')::numeric), 0) from jsonb_array_elements(e->'rows') r)),
    err is null and (e->'totals'->>'net')::numeric = (rv->'totals'->>'net')::numeric
    and (select coalesce(sum((r->>'net')::numeric), 0) from jsonb_array_elements(e->'rows') r) = (e->'totals'->>'net')::numeric);
  insert into dry values ('S06 month compare', 'net_cur = revenue net, previous one month back', coalesce(err, (c->'previous')::text),
    err is null and (c->'totals'->>'net_cur')::numeric = (rv->'totals'->>'net')::numeric and (c->'previous'->>'from')::date = (f - interval '1 month')::date);
  insert into dry values ('S07a filters list', 'specialties / doctors / employees', coalesce(err, (select string_agg(k, ',' order by k) from jsonb_object_keys(fl) k)),
    err is null and fl ? 'specialties' and fl ? 'doctors' and fl ? 'employees');
  spec := fl->'specialties'->>0;
  set local role authenticated;
  begin
    d2 := public.report_case_statement(f, current_date, null, jsonb_build_object('specialty', spec)); rv2 := public.report_revenue_by_doctor(f, current_date, null, jsonb_build_object('specialty', spec));
    e := public.report_cases_by_employee(f, current_date, null, '{"group":"month"}'); c := public.report_cases_compare(f, current_date, null, '{"mode":"year","dim":"doctor"}'); err := null;
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('S07b department filter', 'net = revenue_by_doctor same department', coalesce(err, coalesce(spec, '—') || ': ' || (d2->'totals'->>'net') || ' vs ' || (rv2->'totals'->>'net')),
    err is null and (spec is null or (d2->'totals'->>'net')::numeric = (rv2->'totals'->>'net')::numeric));
  insert into dry values ('S05b monthly grouping + S06b year mode', 'group month, previous one year back', coalesce(err, (e->>'group') || ' ' || (c->'previous'->>'from')),
    err is null and e->>'group' = 'month' and (c->'previous'->>'from')::date = (f - interval '1 year')::date and c->>'dim' = 'doctor');
  set local role authenticated;
  begin perform public.report_case_statement(date '2020-01-01', current_date, null, '{}'); err := null; exception when others then err := sqlerrm; end;
  begin perform public.report_case_statement(date '2019-12-31', current_date, null, '{}'); err2 := 'not refused'; exception when others then err2 := sqlerrm; end;
  reset role;
  insert into dry values ('S08 «منذ البداية» ok, before 2020 refused', 'ok / راجع الفترة', coalesce(err, 'ok') || ' / ' || err2, err is null and err2 = 'راجع الفترة');

  if acc_uid is null then
    insert into dry values ('S09 accountant runs the detail', 'allowed', 'no accountant account (skipped)', true);
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', acc_uid::text, true);
    set local role authenticated;
    begin perform public.report_case_statement(f, current_date, null, '{}'); err := null; exception when others then err := sqlerrm; end;
    reset role;
    insert into dry values ('S09 accountant runs the detail', 'allowed', coalesce(err, 'ok'), err is null);
  end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  set local role authenticated;
  begin perform public.report_case_statement(f, current_date, null, '{}'); errs := errs || 'detail:allowed '; exception when others then errs := errs || 'detail:refused '; end;
  begin perform public.report_cases_by_employee(f, current_date, null, '{}'); errs := errs || 'emp:allowed '; exception when others then errs := errs || 'emp:refused '; end;
  begin perform public.report_cases_compare(f, current_date, null, '{}'); errs := errs || 'cmp:allowed '; exception when others then errs := errs || 'cmp:refused '; end;
  begin perform public.report_case_filters(null); errs := errs || 'filters:allowed'; exception when others then errs := errs || 'filters:refused'; end;
  reset role;
  insert into dry values ('S10 plain reception refused', 'all 4 refused', errs, errs !~ 'allowed');

  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm_uid::text, true);
  set local role authenticated;
  t0 := clock_timestamp(); perform public.report_case_statement(date '2020-01-01', current_date, null, '{}'); ms1 := (extract(epoch from clock_timestamp() - t0) * 1000)::int;
  t0 := clock_timestamp(); perform public.report_cases_by_employee(date '2020-01-01', current_date, null, '{"group":"month"}'); ms2 := (extract(epoch from clock_timestamp() - t0) * 1000)::int;
  t0 := clock_timestamp(); perform public.report_cases_compare(date '2020-01-01', current_date, null, '{}'); ms3 := (extract(epoch from clock_timestamp() - t0) * 1000)::int;
  reset role;
  select (select count(*) from clinic_reception.orders) + (select count(*) from clinic_reception.payments) + (select count(*) from clinic_reception.visits) into n1;
  insert into dry values ('S11 nothing written', 'counts unchanged', n0 || ' → ' || n1, n0 = n1);
  insert into dry values ('S12 timing since 2020-01-01 (ms)', 'each < 8000', 'detail ' || ms1 || ' / emp ' || ms2 || ' / cmp ' || ms3, ms1 < 8000 and ms2 < 8000 and ms3 < 8000);
end $t$;
select ok, step, left(actual, 60) actual, left(expected, 40) expected from dry order by ok, step;
rollback;
