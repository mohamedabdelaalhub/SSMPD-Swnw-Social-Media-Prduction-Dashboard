-- Live dry-run of 20261216130000_social_cases_lists.sql («تفاصيل الحالات» + «الحجوزات» of the social media cases report, read-only). NEEDS 20261215800000 applied.
-- ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. ISOLATED FIXTURE: a throwaway doctor + 2 services + 3 FAKE patients + 1 lead + 3 bookings
-- (30/31/32 days ahead) + 2 service lines + invoices + one reschedule audit row, created inside the transaction — it never touches a real booking and prints no real patient data.
-- Output: ONE table, FAILURES FIRST, ok is the first column, 'actual' cut at 60 chars. Calls run AS the real role (set local role authenticated + jwt sub).
--   L1 manager runs it   L2 two service lines of the lead booking (totals / discount / contract share)   L3 no-show + cancelled are bookings, not lines
--   L4 «اتغيّر ميعاده» + how many times (from the audit) + who booked   L5 names only with the data permission, no phone   L6 plain reception refused
--   L7 timing 30 / 90 days (< 8 s)   L8 read-only
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<

do $$ begin
  if to_regprocedure('public.report_social_cases(date,date,uuid)') is null then raise exception 'طبّق 20261215800000 (تقرير حالات السوشيال) الأول'; end if;
  if to_regprocedure('public.report_require(text)') is null or to_regprocedure('public.report_check_period(date,date)') is null
     or to_regprocedure('public.report_workspaces(uuid)') is null or to_regprocedure('public.money_scope()') is null
     or to_regprocedure('clinic_reception.lead_sourced(uuid)') is null then raise exception 'مكونات التقارير أو الليدز مش موجودة'; end if;
  if to_regprocedure('public.report_social_cases_detail(date,date,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the cohort of report_social_cases, one row per booking (cancelled ones included; the callers filter) — internal, not granted
create function clinic_reception.social_case_cohort(p_from date, p_to date, p_branch uuid)
returns table(appointment_id uuid, kind text, src text, campaign text)
language sql stable security definer set search_path = pg_catalog, public as $$
  with ap as (
    select a.id, a.source asrc, a.created_at, t.lead_id, t.source tsrc,
           coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')) campaign,
           coalesce((select clinic_reception.lead_sourced(a.id)), false) lead_driven
      from clinic_reception.appointments a
      join public.report_workspaces(p_branch) w on w.workspace_id = a.workspace_id
      left join clinic_reception.attributions t on t.appointment_id = a.id
     where (a.created_at at time zone 'Africa/Cairo')::date between p_from and p_to and coalesce(a.source, '') <> 'sandbox')
  select ap.id,
         case when ap.lead_driven then 'lead'
              when ap.lead_id is null and ap.asrc in ('whatsapp', 'messenger', 'instagram', 'facebook', 'facebook_form', 'ad') then 'direct' end,
         case when ap.lead_driven then coalesce(ap.tsrc, ap.asrc) else ap.asrc end,
         ap.campaign
    from ap
   where ap.lead_driven or (ap.lead_id is null and ap.asrc in ('whatsapp', 'messenger', 'instagram', 'facebook', 'facebook_form', 'ad'))
$$;
revoke all on function clinic_reception.social_case_cohort(date, date, uuid) from public, anon, authenticated;

create function public.report_social_cases_detail(p_from date, p_to date, p_branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare
  v jsonb; mny boolean; nm boolean; cap constant int := 1500;
begin
  perform public.report_require('social_cases');
  perform public.report_check_period(p_from, p_to);
  mny := public.money_scope() = 'all';
  nm := coalesce(public.can_access_leads(), false) or coalesce(public.has_archive_access(), false);

  with co as (select * from clinic_reception.social_case_cohort(p_from, p_to, p_branch)),
  lines as (
    select a.created_at booked_at, a.id appointment_id, o.created_at order_at, pt.file_no, pt.name pname, pr.name doctor, s.name service,
           o.quantity, o.price, round(o.price * o.quantity * o.discount / 100, 2) discount_amt, round(o.price * o.quantity * (1 - o.discount / 100), 2) total,
           coalesce(i.payer_amount, 0) share, co.src, co.kind
      from co
      join clinic_reception.appointments a on a.id = co.appointment_id and a.status <> 'cancelled'
      join clinic_reception.visits vs on vs.appointment_id = a.id
      join clinic_reception.orders o on o.visit_id = vs.id and o.status <> 'cancelled'
      join clinic_reception.services s on s.id = o.service_id
      join clinic_reception.providers pr on pr.id = o.provider_id
      join clinic_reception.patients pt on pt.id = a.patient_id
      left join clinic_reception.invoices i on i.order_id = o.id),
  lim as (select *, count(*) over () n from lines order by booked_at desc, appointment_id, order_at limit cap),
  bk as (
    select a.created_at booked_at, a.starts_at, a.id, a.status, pt.file_no, pt.name pname, s.department, pr.name doctor, s.name service, co.src, co.kind,
           (select count(*) from clinic_reception.audit au where au.action = 'reschedule' and au.entity_id = a.id)::int reschedules,
           ad.name booked_by
      from co
      join clinic_reception.appointments a on a.id = co.appointment_id
      join clinic_reception.services s on s.id = a.service_id
      join clinic_reception.providers pr on pr.id = a.provider_id
      join clinic_reception.patients pt on pt.id = a.patient_id
      left join public.admins ad on ad.id = a.created_by),
  blim as (select *, count(*) over () n from bk order by starts_at desc, id limit cap)
  select jsonb_build_object(
    'from', p_from, 'to', p_to, 'money', mny, 'names', nm, 'cap', cap,
    'cases', coalesce((select jsonb_agg(jsonb_build_object('appointment_id', appointment_id, 'booked_at', booked_at,
        'file', case when nm then file_no end, 'name', case when nm then pname end, 'doctor', doctor, 'service', service, 'quantity', quantity,
        'price', case when mny then price end, 'discount', case when mny then discount_amt end, 'total', case when mny then total end,
        'share', case when mny then share end, 'source', src, 'kind', kind) order by booked_at desc, appointment_id, order_at) from lim), '[]'::jsonb),
    'cases_total', coalesce((select max(n) from lim), 0),
    'bookings', coalesce((select jsonb_agg(jsonb_build_object('appointment_id', id, 'booked_at', booked_at, 'starts_at', starts_at,
        'file', case when nm then file_no end, 'name', case when nm then pname end, 'specialty', department, 'doctor', doctor, 'service', service,
        'status', status, 'rescheduled', reschedules > 0, 'reschedule_count', reschedules, 'source', src, 'kind', kind, 'booked_by', booked_by) order by starts_at desc, id) from blim), '[]'::jsonb),
    'bookings_total', coalesce((select max(n) from blim), 0))
    into v;
  return v;
end $$;
revoke all on function public.report_social_cases_detail(date, date, uuid) from public, anon;
grant execute on function public.report_social_cases_detail(date, date, uuid) to authenticated;
comment on function public.report_social_cases_detail(date, date, uuid) is 'تقرير حالات السوشيال ميديا — القايمتين التفصيليتين (2026-12-16): للقراءة بس، الفلوس بـmoney_scope=all، الأسماء بصلاحية البيانات';
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare t0 timestamptz; ms30 int; ms90 int; ws uuid; rec_uid uuid; rec_id uuid; gm_uid uuid; prov uuid := gen_random_uuid(); svc uuid := gen_random_uuid(); svc2 uuid := gen_random_uuid();
  pa uuid; pb uuid; pc uuid; lid uuid := gen_random_uuid(); a_lead uuid; a_dir uuid; a_can uuid; va uuid; o1 uuid := gen_random_uuid(); o2 uuid := gen_random_uuid();
  r jsonb; err text; n0 int; n1 int; d0 timestamptz := date_trunc('day', now()) + interval '10 hours'; nm boolean;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id, xr_a.id into rec_uid, rec_id from public.admins xr_a where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  select user_id into gm_uid from public.admins where active and role in ('general_manager', 'super_admin') and user_id is not null order by created_at limit 1;
  if ws is null or rec_uid is null or gm_uid is null then raise exception 'dry-run: no live workspace / plain reception / manager'; end if;
  -- FIXTURE (throwaway, inside the transaction): doctor, 2 services, 3 fake patients, a lead, 3 bookings (30-32 days ahead), 2 service lines, invoices, one reschedule audit row
  insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers, to_jsonb(x) || jsonb_build_object('id', prov, 'name', 'د. اختبار حي SCL'))).* from clinic_reception.providers x where x.workspace_id = ws limit 1;
  insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(x) || jsonb_build_object('id', svc, 'code', 'SCL-' || substr(md5(random()::text), 1, 6), 'name', 'خدمة اختبار SCL 1'))).* from clinic_reception.services x where x.workspace_id = ws limit 1;
  insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(x) || jsonb_build_object('id', svc2, 'code', 'SCL-' || substr(md5(random()::text), 1, 6), 'name', 'خدمة اختبار SCL 2'))).* from clinic_reception.services x where x.workspace_id = ws limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'SCL-' || substr(md5(random()::text), 1, 8), 'مريض اختبار SCL 1', '01099999991', rec_id) returning id into pa;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'SCL-' || substr(md5(random()::text), 1, 8), 'مريض اختبار SCL 2', '01099999992', rec_id) returning id into pb;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'SCL-' || substr(md5(random()::text), 1, 8), 'مريض اختبار SCL 3', '01099999993', rec_id) returning id into pc;
  insert into public.leads(id, customer_name, phone_raw, phone_normalized, source, current_status) values (lid, 'ليد اختبار SCL', '01099999991', public.normalize_phone_eg('01099999991'), 'whatsapp', 'new');
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, status, created_by) values (ws, pa, prov, svc, d0 + interval '30 days', d0 + interval '30 days 15 minutes', 'whatsapp', 'completed', rec_id) returning id into a_lead;
  insert into clinic_reception.attributions(appointment_id, workspace_id, lead_id, source, evidence, notes, created_by, snapshot) values (a_lead, ws, lid, 'whatsapp', 'tracked', 'SCL', rec_id, '{}'::jsonb);
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, status, created_by) values (ws, pb, prov, svc, d0 + interval '31 days', d0 + interval '31 days 15 minutes', 'instagram', 'no_show', rec_id) returning id into a_dir;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, status, created_by) values (ws, pc, prov, svc, d0 + interval '32 days', d0 + interval '32 days 15 minutes', 'facebook', 'cancelled', rec_id) returning id into a_can;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_by) values (ws, a_lead, pa, rec_id) returning id into va;
  insert into clinic_reception.orders(id, workspace_id, visit_id, service_id, provider_id, quantity, price, discount, snapshot, status, created_by) values (o1, ws, va, svc, prov, 1, 400, 0, '{}'::jsonb, 'completed', rec_id);
  insert into clinic_reception.orders(id, workspace_id, visit_id, service_id, provider_id, quantity, price, discount, snapshot, status, created_by) values (o2, ws, va, svc2, prov, 2, 300, 10, '{}'::jsonb, 'completed', rec_id);
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, payer_amount, description) values (ws, pa, va, o1, 'service', 400, 0, 'SCL'), (ws, pa, va, o2, 'service', 540, 100, 'SCL');
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id) values (ws, rec_id, 'reschedule', a_lead), (ws, rec_id, 'reschedule', a_lead);
  select count(*) into n0 from clinic_reception.appointments;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm_uid::text, true);
  set local role authenticated;
  begin r := public.report_social_cases_detail(current_date - 1, current_date, null); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  nm := coalesce((r->>'names')::boolean, false);
  insert into dry values ('L1 manager runs the detail', 'ok + cases/bookings/money keys', coalesce(err, 'cases=' || (r->>'cases_total') || ' bookings=' || (r->>'bookings_total')),
    err is null and r ? 'cases' and r ? 'bookings' and r ? 'cases_total' and r ? 'bookings_total' and (r->>'money') = 'true');
  insert into dry values ('L2 two service lines of the lead booking', 'totals 400 and 540, share 100, kind lead', coalesce(err, (select string_agg((e->>'total') || '/' || coalesce(e->>'share', '-'), ' ' order by (e->>'total')::numeric) from jsonb_array_elements(r->'cases') e where e->>'appointment_id' = a_lead::text)),
    err is null and (select count(*) from jsonb_array_elements(r->'cases') e where e->>'appointment_id' = a_lead::text and e->>'kind' = 'lead') = 2
    and exists (select 1 from jsonb_array_elements(r->'cases') e where e->>'appointment_id' = a_lead::text and (e->>'total')::numeric = 540 and (e->>'discount')::numeric = 60 and (e->>'share')::numeric = 100)
    and exists (select 1 from jsonb_array_elements(r->'cases') e where e->>'appointment_id' = a_lead::text and (e->>'total')::numeric = 400));
  insert into dry values ('L3 no-show + cancelled are bookings, not lines', 'both in bookings; not in cases', coalesce(err, 'cases_for_dir=' || (select count(*) from jsonb_array_elements(r->'cases') e where e->>'appointment_id' in (a_dir::text, a_can::text))),
    err is null and exists (select 1 from jsonb_array_elements(r->'bookings') e where e->>'appointment_id' = a_dir::text and e->>'status' = 'no_show' and e->>'kind' = 'direct')
    and exists (select 1 from jsonb_array_elements(r->'bookings') e where e->>'appointment_id' = a_can::text and e->>'status' = 'cancelled')
    and not exists (select 1 from jsonb_array_elements(r->'cases') e where e->>'appointment_id' in (a_dir::text, a_can::text)));
  insert into dry values ('L4 reschedule flag/count + who booked', 'count 2 on the lead booking only, booked_by set', coalesce(err, 'ok'),
    err is null and exists (select 1 from jsonb_array_elements(r->'bookings') e where e->>'appointment_id' = a_lead::text and (e->>'rescheduled')::boolean and (e->>'reschedule_count')::int = 2 and nullif(e->>'booked_by', '') is not null)
    and exists (select 1 from jsonb_array_elements(r->'bookings') e where e->>'appointment_id' = a_dir::text and not (e->>'rescheduled')::boolean));
  insert into dry values ('L5 names only with the data permission, no phone', 'names=' || nm::text || ' and the fake name matches that', coalesce(err, 'names=' || nm::text),
    err is null and (not nm or exists (select 1 from jsonb_array_elements(r->'cases') e where e->>'appointment_id' = a_lead::text and e->>'name' like 'مريض اختبار SCL%'))
    and (nm or not exists (select 1 from jsonb_array_elements(r->'cases') e where e->>'name' is not null))
    and position('01099999' in r::text) = 0);
  -- plain reception: refused
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  set local role authenticated;
  begin r := public.report_social_cases_detail(current_date - 1, current_date, null); err := 'accepted'; exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('L6 plain reception refused', 'refused (no permission)', err, err <> 'accepted');
  -- timing as the manager
  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm_uid::text, true);
  set local role authenticated;
  t0 := clock_timestamp(); perform public.report_social_cases_detail(current_date - 30, current_date, null); ms30 := (extract(epoch from clock_timestamp() - t0) * 1000)::int;
  t0 := clock_timestamp(); perform public.report_social_cases_detail(current_date - 90, current_date, null); ms90 := (extract(epoch from clock_timestamp() - t0) * 1000)::int;
  reset role;
  insert into dry values ('L7 timing 30 / 90 days', '< 8000 ms each', '30d=' || ms30 || 'ms 90d=' || ms90 || 'ms', ms30 < 8000 and ms90 < 8000);
  select count(*) into n1 from clinic_reception.appointments;
  insert into dry values ('L8 read-only', 'appointments count unchanged', n0 || ' → ' || n1, n0 = n1);
end $t$;
select ok, step, left(actual, 60) actual, left(expected, 40) expected from dry order by ok, step;
rollback;
