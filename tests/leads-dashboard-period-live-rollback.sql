-- Live dry-run of 20261205320000_leads_dashboard_period.sql in ONE transaction that ends in ROLLBACK (nothing persists).
-- Needs 20261205300000 (#1133) applied first. Migration body copied verbatim (tests/leads-dashboard-period-sql.cjs checks it).
-- As the real roles on the live server:
--   1) super_admin: the dashboard figures for «اليوم» / «آخر 7 أيام» / «الشهر ده» / «كل الوقت» / a custom range, side by side with
--      the OLD live totals (what the tiles showed before) — printed; amounts present;
--   2) a customer_service user with the leads grant (if any): counts, money_hidden = true, no amounts;
--   3) a designer without the grant: refused (42501).
-- Run: psql -v ON_ERROR_STOP=1 -f tests/leads-dashboard-period-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.lead_counts_booked(uuid)') is null or to_regprocedure('clinic_reception.lead_sourced(uuid)') is null then
    raise exception 'طبّق 20261205300000 (مؤشرات الليدز) الأول'; end if;
  if to_regprocedure('clinic_reception.business_day_cutoff()') is null or to_regprocedure('public.has_leads_archive_grant()') is null
     or to_regprocedure('public.has_role_for(uuid,text)') is null or to_regprocedure('public.my_admin_id()') is null then
    raise exception 'دوال يوم الشغل / الصلاحيات غير موجودة'; end if;
  if to_regprocedure('public.leads_dashboard_kpis(date,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.leads_dashboard_kpis(p_from date default null, p_to date default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare
  me uuid := public.my_admin_id();
  money boolean;
  cut interval := clinic_reception.business_day_cutoff() - time '00:00';
  t0 timestamptz;
  t1 timestamptz;
  closed_set text[] := array['service_done', 'rejected', 'no_response', 'invalid_number'];
  out jsonb;
begin
  if me is null then raise exception 'سجّل دخولك تاني' using errcode = '42501'; end if;
  money := public.has_role_for(me, 'super_admin') or public.has_role_for(me, 'general_manager')
        or public.has_role_for(me, 'financial_manager') or public.has_role_for(me, 'accountant');
  if not (money or public.has_leads_archive_grant()) then
    raise exception 'تقارير الليدز تحتاج صلاحية أرشيف الليدز أو دور إداري' using errcode = '42501';
  end if;
  if p_from is not null and p_to is not null and p_to < p_from then raise exception 'تاريخ البداية بعد النهاية' using errcode = '22023'; end if;
  t0 := case when p_from is null then '-infinity'::timestamptz else (p_from::timestamp + cut) at time zone 'Africa/Cairo' end;
  t1 := case when p_to is null then 'infinity'::timestamptz else ((p_to + 1)::timestamp + cut) at time zone 'Africa/Cairo' end;

  with came as (
    select l.id, l.current_status, l.acquisition_type from public.leads l
     where l.created_at >= t0 and l.created_at < t1),
  closed_now as (
    select l.id, coalesce((select max(s.changed_at) from public.lead_status_log s where s.lead_id = l.id and s.new_status = any(closed_set)),
                          l.created_at) closed_at
      from public.leads l where l.current_status = any(closed_set)),
  bk as (
    select l.id,
           coalesce((select min(a.created_at) from clinic_reception.attributions t
                       join clinic_reception.appointments a on a.id = t.appointment_id and a.status <> 'cancelled'
                       join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
                      where t.lead_id = l.id and clinic_reception.lead_sourced(a.id)),
                    case when l.booking_date is not null then (l.booking_date::timestamp + cut) at time zone 'Africa/Cairo' end) booked_at
      from public.leads l
     where public.lead_counts_booked(l.id)),
  inv as (
    select i.amount, nullif(trim(ld.requested_department), '') dept, ld.booked_by
      from public.lead_invoices i join public.leads ld on ld.id = i.lead_id
     where i.uploaded_at >= t0 and i.uploaded_at < t1)
  select jsonb_build_object(
    'from', p_from, 'to', p_to, 'business_day_cutoff', to_char(clinic_reception.business_day_cutoff(), 'HH24:MI'),
    'open', (select count(*) from came where not (current_status = any(closed_set))),
    'closed', (select count(*) from closed_now where closed_at >= t0 and closed_at < t1),
    'booked', (select count(*) from bk where booked_at >= t0 and booked_at < t1),
    'by_status', coalesce((select jsonb_object_agg(current_status, n) from (select current_status, count(*) n from came group by 1) s), '{}'::jsonb),
    'by_acquisition_type', jsonb_build_object(
       'organic', (select count(*) from came where acquisition_type = 'organic'),
       'ad', (select count(*) from came where acquisition_type = 'ad'),
       'unknown', (select count(*) from came where acquisition_type is distinct from 'organic' and acquisition_type is distinct from 'ad')),
    'invoices_count', (select count(*) from inv),
    'money_hidden', not money,
    'total_income', case when money then (select coalesce(sum(amount), 0) from inv) end,
    'income_by_employee', coalesce((select jsonb_agg(jsonb_build_object('employee_id', e.booked_by,
         'employee_name', case when e.booked_by is null then 'غير معروف' else coalesce(ad.name, '—') end,
         'invoices_count', e.n, 'total', case when money then e.total end) order by e.total desc nulls last, e.n desc)
       from (select booked_by, count(*) n, sum(amount) total from inv group by booked_by) e left join public.admins ad on ad.id = e.booked_by), '[]'::jsonb),
    'income_by_department', coalesce((select jsonb_agg(jsonb_build_object('department', coalesce(d.dept, 'غير محدد'),
         'invoices_count', d.n, 'total', case when money then d.total end) order by d.total desc nulls last, d.n desc)
       from (select dept, count(*) n, sum(amount) total from inv group by dept) d), '[]'::jsonb))
  into out;
  return out;
end $$;
revoke all on function public.leads_dashboard_kpis(date, date) from public, anon;
grant execute on function public.leads_dashboard_kpis(date, date) to authenticated;

notify pgrst, 'reload schema';

create temp table ldp(step text, ok boolean, detail text) on commit drop;
grant all on ldp to authenticated;
insert into ldp
select '0 old live totals (what the tiles showed before)', true,
       format('open=%s closed=%s booked(status booked)=%s', count(*) filter (where current_status not in ('service_done','rejected','no_response','invalid_number')),
              count(*) filter (where current_status in ('service_done','rejected','no_response','invalid_number')), count(*) filter (where current_status = 'booked'))
  from public.leads;
do $$ declare sa uuid; cs uuid; dz uuid; r jsonb; t date := clinic_reception.business_day(now()); p record;
begin
  select coalesce(user_id, id) into sa from public.admins where active and role = 'super_admin' order by id limit 1;
  select coalesce(user_id, id) into cs from public.admins a where active and has_leads_archive_access is true
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','general_manager','financial_manager','accountant'))
     and a.role not in ('super_admin','general_manager','financial_manager','accountant') order by id limit 1;
  select coalesce(user_id, id) into dz from public.admins a where active and role = 'designer' and has_leads_archive_access is not true
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id) order by id limit 1;
  if sa is null then raise exception 'super_admin missing'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa::text, true);
  execute 'set local role authenticated';
  for p in select * from (values ('اليوم', t, t), ('آخر 7 أيام', t - 6, t), ('الشهر ده', date_trunc('month', t)::date, t), ('كل الوقت', null::date, null::date), ('نوفمبر', date '2026-11-01', date '2026-11-30')) v(lbl, f, tt) loop
    r := public.leads_dashboard_kpis(p.f, p.tt);
    insert into ldp values ('1 super_admin ' || p.lbl, jsonb_typeof(r) = 'object' and (r->>'money_hidden')::boolean = false and r ? 'total_income',
      format('open=%s closed=%s booked=%s invoices=%s income=%s statuses=%s', r->>'open', r->>'closed', r->>'booked', r->>'invoices_count', r->>'total_income', r->'by_status'));
  end loop;
  execute 'reset role';
  if cs is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', cs, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', cs::text, true);
    execute 'set local role authenticated';
    r := public.leads_dashboard_kpis(t - 6, t);
    execute 'reset role';
    insert into ldp values ('2 leads grant (no money role)', (r->>'money_hidden')::boolean and r->>'total_income' is null, format('open=%s invoices=%s', r->>'open', r->>'invoices_count'));
  else insert into ldp values ('2 leads grant (no money role)', true, 'no such user — skipped'); end if;
  if dz is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', dz, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', dz::text, true);
    begin
      execute 'set local role authenticated';
      r := public.leads_dashboard_kpis(t, t);
      execute 'reset role';
      insert into ldp values ('3 designer refused', false, 'NOT refused');
    exception when insufficient_privilege then execute 'reset role'; insert into ldp values ('3 designer refused', true, sqlerrm);
    end;
  else insert into ldp values ('3 designer refused', true, 'no plain designer — skipped'); end if;
end $$;
select step, ok, detail from ldp order by step;
do $$ begin if exists (select 1 from ldp where not ok) then raise exception 'leads_dashboard_kpis live check failed'; end if; end $$;
rollback;
