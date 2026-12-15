-- Live dry-run of 20261215800000_social_cases_report.sql («تقرير حالات السوشيال ميديا», read-only report).
-- ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. ISOLATED FIXTURE: a throwaway doctor + service + 3 patients + 1 lead + 3 bookings
-- (30/31 days ahead, and one booked 2026-11-20 with source unknown) created inside the transaction — it never touches a real booking. Output: ONE table, ids / counts only,
-- FAILURES FIRST, ok is the first column, 'actual' cut at 60 characters. Calls run AS the real role (set local role authenticated + jwt sub).
--   S1 general manager / super admin runs the report → all sections + money lines   S2 direct social booking → kind direct
--   S3 lead-linked booking → kind lead (funnel leads >= 1)   S4 cash taken before an invoice → its own line, not in «collected»
--   S5 Meta conversations next to recorded leads + gap   S6 old booking with unknown source → own kind unknown_old
--   S7 a plain reception account → refused   S8 the report changed nothing   S9 timing: 30 and 90 days, ms (must stay under 8 s)
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<

do $$ begin
  if to_regprocedure('public.report_require(text)') is null or to_regprocedure('public.report_check_period(date,date)') is null
     or to_regprocedure('public.report_workspaces(uuid)') is null or to_regprocedure('public.money_scope()') is null
     or to_regprocedure('clinic_reception.lead_sourced(uuid)') is null or to_regprocedure('clinic_reception.platform_cut(uuid,numeric)') is null
     or to_regprocedure('public.lead_counts_booked(uuid)') is null or to_regclass('public.meta_ads_daily') is null then
    raise exception 'مكونات التقارير أو الليدز أو الحسابات مش موجودة';
  end if;
  if to_regprocedure('public.report_social_cases(date,date,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- one row of money per booking (internal; not granted). Same formulas as clinic_reception.lead_revenue_rows, but for ANY booking (no lead needed).
create function clinic_reception.social_case_money(p_appointment uuid)
returns table(billed numeric, discount numeric, collected numeric, doctor numeric, referral numeric, platform numeric, supplies numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  with inv as (
    select i.id, i.amount, i.order_id, i.workspace_id,
           coalesce((select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id), 0) paid,
           coalesce((select sum(r.amount) from clinic_reception.requests r where r.workspace_id = i.workspace_id and r.subject_id = i.id
                      and r.kind in ('credit_note', 'service_void') and r.status = 'approved'), 0) back
      from clinic_reception.visits v join clinic_reception.invoices i on i.visit_id = v.id
     where v.appointment_id = p_appointment),
  c as (
    select inv.*, greatest(inv.paid - inv.back, 0) got, o.id oid, o.status ostatus, round(o.price * o.quantity * (1 - o.discount / 100), 2) onet
      from inv left join clinic_reception.orders o on o.id = inv.order_id),
  m as (
    select c.*, case when c.oid is null or c.ostatus <> 'completed' or c.got = 0 then 0 else least(c.got / nullif(c.amount, 0), 1) end share from c)
  select coalesce((select sum(amount) from inv), 0),
         coalesce((select sum(round(o.price * o.quantity * o.discount / 100, 2)) from clinic_reception.visits v
                     join clinic_reception.orders o on o.visit_id = v.id and o.status = 'completed' where v.appointment_id = p_appointment), 0),
         coalesce((select sum(got) from c), 0),
         coalesce((select sum(round(m.share * (
           coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                      where j.workspace_id = m.workspace_id and j.source_id = m.oid
                        and j.source in ('doctor_fee', 'doctor_contractual', 'doctor_credit_note', 'doctor_fee_platform')), 0)
           - coalesce((select sum(l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '1194'
                      where j.workspace_id = m.workspace_id and j.source_id = m.oid and j.source = 'doctor_receivable_platform'), 0)), 2)) from m), 0),
         coalesce((select sum(round(m.share * coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                      where j.workspace_id = m.workspace_id and j.source_id = m.oid
                        and j.source in ('referral_fee', 'referral_reversal', 'referral_restore')), 0), 2)) from m), 0),
         coalesce((select sum(round(m.share * coalesce(clinic_reception.platform_cut(m.oid, m.onet), 0), 2)) from m), 0),
         coalesce((select round(sum(-mv.quantity * mv.unit_cost), 2) from clinic_reception.visits v
                     join clinic_reception.orders o on o.visit_id = v.id
                     join clinic_reception.movements mv on mv.source_id = o.id and mv.kind in ('included', 'sale') and mv.workspace_id = v.workspace_id
                    where v.appointment_id = p_appointment), 0)
$$;
revoke all on function clinic_reception.social_case_money(uuid) from public, anon, authenticated;

create function public.report_social_cases(p_from date, p_to date, p_branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare
  v jsonb; mny boolean; nm boolean; meta_ok boolean;
  ads_msgs numeric := 0; ads_spend numeric := 0;
begin
  perform public.report_require('social_cases');
  perform public.report_check_period(p_from, p_to);
  mny := public.money_scope() = 'all';
  nm := coalesce(public.can_access_leads(), false) or coalesce(public.has_archive_access(), false);
  meta_ok := p_branch is null or p_branch = public.default_branch_id();   -- Meta pages belong to the default branch (same rule as report_ad_funnel)
  if meta_ok then
    select coalesce(sum(msg_started), 0), coalesce(sum(spend), 0) into ads_msgs, ads_spend from public.meta_ads_daily where day between p_from and p_to;
  end if;

  with ld as (   -- leads of the period that came from social / ads
    select l.id, l.customer_name, l.source, l.assigned_to, l.current_status, l.received_at,
           (select min(la.attempt_date) from public.lead_attempts la where la.lead_id = l.id) first_at,
           (select count(*) from public.lead_attempts la where la.lead_id = l.id) attempts,
           public.lead_counts_booked(l.id) booked, public.lead_counts_attended(l.id) attended
      from public.leads l
     where (l.received_at at time zone 'Africa/Cairo')::date between p_from and p_to
       and (p_branch is null or l.branch_id = p_branch)
       and (l.source in ('whatsapp', 'messenger', 'instagram', 'facebook', 'facebook_form') or l.acquisition_type = 'ad')),
  ap as (        -- bookings of the period, live workspaces, not cancelled
    select a.id, a.status, a.source asrc, a.created_at, a.starts_at, a.patient_id, a.workspace_id,
           t.lead_id, t.source tsrc, coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')) campaign, t.campaign_id,
           coalesce((select clinic_reception.lead_sourced(a.id)), false) lead_driven
      from clinic_reception.appointments a
      join public.report_workspaces(p_branch) w on w.workspace_id = a.workspace_id
      left join clinic_reception.attributions t on t.appointment_id = a.id
     where (a.created_at at time zone 'Africa/Cairo')::date between p_from and p_to
       and a.status <> 'cancelled' and coalesce(a.source, '') <> 'sandbox'),
  cs as (
    select ap.*,
           case when ap.lead_driven then 'lead'
                when ap.lead_id is null and ap.asrc in ('whatsapp', 'messenger', 'instagram', 'facebook', 'facebook_form', 'ad') then 'direct'
                when ap.lead_id is null and coalesce(ap.asrc, 'unknown') in ('unknown', '') and (ap.created_at at time zone 'Africa/Cairo')::date < date '2026-12-02' then 'unknown_old'
                else null end kind,
           case when ap.lead_driven then coalesce(ap.tsrc, ap.asrc) else ap.asrc end src
      from ap),
  c as (
    select cs.*, (cs.status in ('arrived', 'completed')) came, mo.billed, mo.discount, mo.collected, mo.doctor, mo.referral, mo.platform, mo.supplies,
           cp.name pname
      from cs
      left join lateral clinic_reception.social_case_money(cs.id) mo on true
      left join clinic_reception.patients cp on cp.id = cs.patient_id
     where cs.kind is not null),
  pre as (       -- cash taken and not yet on any invoice, per patient of these cases
    select coalesce(sum(greatest(x.cash - x.used, 0)), 0) amt
      from (select p.patient_id,
                   coalesce((select sum(py.amount) from clinic_reception.payments py where py.patient_id = p.patient_id and py.workspace_id = p.workspace_id), 0) cash,
                   coalesce((select sum(al.amount) from clinic_reception.allocations al join clinic_reception.payments py on py.id = al.payment_id
                              where py.patient_id = p.patient_id and py.workspace_id = p.workspace_id), 0) used
              from (select distinct patient_id, workspace_id from c where kind in ('lead', 'direct')) p) x),
  camp as (
    select coalesce(c.campaign, 'بدون حملة') campaign, count(*) bookings, count(*) filter (where came) attended, count(*) filter (where collected > 0) paid_cases,
           sum(collected) collected, c.campaign_id
      from c where kind in ('lead', 'direct') group by coalesce(c.campaign, 'بدون حملة'), c.campaign_id),
  bysrc as (
    select coalesce(src, 'unknown') source, kind, count(*) bookings, count(*) filter (where came) attended, count(*) filter (where collected > 0) paid_cases, sum(collected) collected
      from c where kind in ('lead', 'direct') group by coalesce(src, 'unknown'), kind),
  fu as (
    select coalesce(ad.name, 'مش متوزع') employee, count(*) leads, count(ld.first_at) contacted, count(*) filter (where ld.first_at is null) untouched,
           count(*) filter (where ld.booked) booked, coalesce(sum(ld.attempts), 0) attempts
      from ld left join public.admins ad on ad.id = ld.assigned_to group by ad.name),
  tot as (
    select count(*) filter (where kind in ('lead', 'direct')) bookings, count(*) filter (where kind = 'lead') lead_bookings, count(*) filter (where kind = 'direct') direct_bookings,
           count(*) filter (where kind in ('lead', 'direct') and came) attended, count(*) filter (where kind in ('lead', 'direct') and collected > 0) paid_cases,
           count(*) filter (where kind = 'unknown_old') unk_bookings, count(*) filter (where kind = 'unknown_old' and came) unk_attended,
           coalesce(sum(collected) filter (where kind = 'unknown_old'), 0) unk_collected,
           coalesce(sum(billed) filter (where kind in ('lead', 'direct')), 0) billed, coalesce(sum(discount) filter (where kind in ('lead', 'direct')), 0) discount,
           coalesce(sum(collected) filter (where kind in ('lead', 'direct')), 0) collected, coalesce(sum(doctor) filter (where kind in ('lead', 'direct')), 0) doctor,
           coalesce(sum(referral) filter (where kind in ('lead', 'direct')), 0) referral, coalesce(sum(platform) filter (where kind in ('lead', 'direct')), 0) platform,
           coalesce(sum(supplies) filter (where kind in ('lead', 'direct')), 0) supplies from c)
  select jsonb_build_object(
    'from', p_from, 'to', p_to, 'money', mny, 'names', nm, 'cohort', 'booking_date',
    'spend_label', 'صرف ميتا بس (الإعلانات الممولة على صفحات ميتا)',
    'messages', jsonb_build_object('meta_conversations', case when meta_ok then ads_msgs end, 'recorded_leads', (select count(*) from ld),
                                   'gap', case when meta_ok then ads_msgs - (select count(*) from ld) end, 'meta_included', meta_ok),
    'funnel', (select jsonb_build_object(
        'leads', (select count(*) from ld), 'leads_contacted', (select count(first_at) from ld), 'leads_booked', (select count(*) from ld where booked),
        'leads_attended', (select count(*) from ld where attended),
        'bookings', tot.bookings, 'lead_bookings', tot.lead_bookings, 'direct_bookings', tot.direct_bookings, 'attended', tot.attended, 'paid_cases', tot.paid_cases,
        'unknown_old_bookings', tot.unk_bookings, 'unknown_old_attended', tot.unk_attended,
        'unknown_old_collected', case when mny then tot.unk_collected end) from tot),
    'by_source', coalesce((select jsonb_agg(jsonb_build_object('source', source, 'kind', kind, 'bookings', bookings, 'attended', attended, 'paid_cases', paid_cases,
        'collected', case when mny then collected end) order by bookings desc, source) from bysrc), '[]'::jsonb),
    'by_campaign', coalesce((select jsonb_agg(jsonb_build_object('campaign', campaign, 'bookings', bookings, 'attended', attended, 'paid_cases', paid_cases,
        'collected', case when mny then collected end,
        'spend', case when mny and meta_ok then (select sum(d.spend) from public.meta_ads_daily d where d.campaign_id = camp.campaign_id and d.day between p_from and p_to) end)
        order by bookings desc, campaign) from camp), '[]'::jsonb),
    'money_lines', case when mny then (select jsonb_build_object(
        'billed', tot.billed, 'discount', tot.discount, 'collected', tot.collected, 'remaining', greatest(tot.billed - tot.collected, 0),
        'pre_invoice_cash', (select amt from pre), 'doctor', tot.doctor, 'referral', tot.referral, 'platform', tot.platform, 'supplies', tot.supplies,
        'net_center', tot.collected - tot.doctor - tot.referral - tot.platform - tot.supplies,
        'ad_spend', case when meta_ok then ads_spend end,
        'net_after_marketing', case when meta_ok then tot.collected - tot.doctor - tot.referral - tot.platform - tot.supplies - ads_spend end,
        'cost_per_paid_case', case when meta_ok and tot.paid_cases > 0 then round(ads_spend / tot.paid_cases, 2) end) from tot) end,
    'followup', coalesce((select jsonb_agg(to_jsonb(fu) order by leads desc, employee) from fu), '[]'::jsonb),
    'unbooked', coalesce((select jsonb_agg(jsonb_build_object('lead_id', x.id, 'name', case when nm then x.customer_name end, 'source', x.source, 'status', x.current_status,
        'employee', x.employee, 'received_at', x.received_at, 'attempts', x.attempts, 'untouched', x.first_at is null) order by x.received_at desc)
        from (select ld.*, coalesce(ad.name, 'مش متوزع') employee from ld left join public.admins ad on ad.id = ld.assigned_to where not ld.booked order by ld.received_at desc limit 500) x), '[]'::jsonb),
    'unbooked_total', (select count(*) from ld where not booked),
    'cases', coalesce((select jsonb_agg(jsonb_build_object('appointment_id', x.id, 'name', case when nm then x.pname end, 'kind', x.kind, 'source', x.src, 'campaign', x.campaign,
        'booked_at', x.created_at, 'visit_at', x.starts_at, 'status', x.status, 'attended', x.came, 'collected', case when mny then x.collected end,
        'billed', case when mny then x.billed end) order by x.created_at desc)
        from (select * from c where kind is not null order by created_at desc limit 1500) x), '[]'::jsonb),
    'cases_total', (select count(*) from c))
    into v;
  return v;
end $$;
revoke all on function public.report_social_cases(date, date, uuid) from public, anon;
grant execute on function public.report_social_cases(date, date, uuid) to authenticated;
comment on function public.report_social_cases(date, date, uuid) is 'تقرير حالات السوشيال ميديا (2026-12-15): للقراءة بس — المسار من الرسالة للدفع، الفلوس بتظهر لـmoney_scope=all بس';

insert into public.report_registry(code, title, area, sort, sensitive) values ('social_cases', 'تقرير حالات السوشيال ميديا', 'marketing', 175, true);
insert into public.report_access(report_code, role) values ('social_cases', 'general_manager'), ('social_cases', 'financial_manager');
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare t0 timestamptz; ms30 int; ms90 int; ws uuid; rec_uid uuid; rec_id uuid; gm_uid uuid; prov uuid := gen_random_uuid(); svc uuid := gen_random_uuid(); pat uuid; pat2 uuid; pat3 uuid;
  a_dir uuid; a_lead uuid; a_old uuid; lid uuid := gen_random_uuid(); r jsonb; err text; n0 int; n1 int; d0 timestamptz := date_trunc('day', now()) + interval '10 hours';
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id, xr_a.id into rec_uid, rec_id from public.admins xr_a where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  select user_id into gm_uid from public.admins where active and role in ('general_manager', 'super_admin') and user_id is not null order by created_at limit 1;
  if ws is null or rec_uid is null or gm_uid is null then raise exception 'dry-run: no live workspace / plain reception / manager'; end if;
  -- FIXTURE: throwaway doctor / service / patients / lead / three bookings (never touches a real one)
  insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers, to_jsonb(x) || jsonb_build_object('id', prov, 'name', 'د. اختبار حي SOC'))).* from clinic_reception.providers x where x.workspace_id = ws limit 1;
  insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(x) || jsonb_build_object('id', svc, 'code', 'SOC-' || substr(md5(random()::text), 1, 6), 'name', 'خدمة اختبار SOC'))).* from clinic_reception.services x where x.workspace_id = ws limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'SOC-' || substr(md5(random()::text), 1, 8), 'مريض اختبار SOC 1', '01099999981', rec_id) returning id into pat;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'SOC-' || substr(md5(random()::text), 1, 8), 'مريض اختبار SOC 2', '01099999982', rec_id) returning id into pat2;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'SOC-' || substr(md5(random()::text), 1, 8), 'مريض اختبار SOC 3', '01099999983', rec_id) returning id into pat3;
  insert into public.leads(id, customer_name, phone_raw, phone_normalized, source, current_status) values (lid, 'ليد اختبار SOC', '01099999982', public.normalize_phone_eg('01099999982'), 'whatsapp', 'new');
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, status, created_by) values (ws, pat, prov, svc, d0 + interval '30 days', d0 + interval '30 days 15 minutes', 'whatsapp', 'completed', rec_id) returning id into a_dir;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, status, created_by) values (ws, pat2, prov, svc, d0 + interval '31 days', d0 + interval '31 days 15 minutes', 'whatsapp', 'booked', rec_id) returning id into a_lead;
  insert into clinic_reception.attributions(appointment_id, workspace_id, lead_id, source, evidence, notes, created_by, snapshot) values (a_lead, ws, lid, 'whatsapp', 'tracked', 'SOC', rec_id, '{}'::jsonb);
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, created_by, created_at) values (ws, pat3, prov, svc, '2026-11-20 10:00+02', '2026-11-20 10:15+02', 'unknown', rec_id, '2026-11-20 10:00+02') returning id into a_old;
  insert into clinic_reception.payments(workspace_id, patient_id, method, amount, reference, created_by) values (ws, pat, 'cash', 123, 'SOC-pre', rec_id);
  select count(*) into n0 from clinic_reception.appointments;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm_uid::text, true);
  set local role authenticated;
  begin r := public.report_social_cases(current_date - 1, current_date, null); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('S1 manager runs the report', 'ok, all sections + money', coalesce(err, 'cases=' || (r->>'cases_total')),
    err is null and r ? 'messages' and r ? 'funnel' and r ? 'by_source' and r ? 'by_campaign' and r ? 'followup' and r ? 'unbooked' and r ? 'cases' and jsonb_typeof(r->'money_lines') = 'object');
  insert into dry values ('S2 direct booking = kind direct', 'fixture case direct / whatsapp', coalesce(err, (select e->>'kind' from jsonb_array_elements(r->'cases') e where e->>'appointment_id' = a_dir::text)),
    err is null and exists (select 1 from jsonb_array_elements(r->'cases') e where e->>'appointment_id' = a_dir::text and e->>'kind' = 'direct' and e->>'source' = 'whatsapp' and (e->>'attended')::boolean));
  insert into dry values ('S3 lead-linked booking = kind lead', 'fixture case lead, funnel leads >= 1', coalesce(err, (select e->>'kind' from jsonb_array_elements(r->'cases') e where e->>'appointment_id' = a_lead::text)),
    err is null and exists (select 1 from jsonb_array_elements(r->'cases') e where e->>'appointment_id' = a_lead::text and e->>'kind' = 'lead') and (r->'funnel'->>'leads')::int >= 1);
  insert into dry values ('S4 cash before invoice = own line', 'pre_invoice_cash >= 123, case collected 0', coalesce(err, 'pre=' || (r->'money_lines'->>'pre_invoice_cash')),
    err is null and (r->'money_lines'->>'pre_invoice_cash')::numeric >= 123 and exists (select 1 from jsonb_array_elements(r->'cases') e where e->>'appointment_id' = a_dir::text and (e->>'collected')::numeric = 0));
  insert into dry values ('S5 messages side by side', 'meta + recorded + gap keys', coalesce(err, (r->'messages')::text),
    err is null and (r->'messages') ? 'meta_conversations' and (r->'messages') ? 'recorded_leads' and (r->'messages') ? 'gap');
  set local role authenticated;
  begin r := public.report_social_cases(date '2026-11-20', date '2026-11-20', null); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('S6 old unknown source = own line', 'kind unknown_old, counted on its own line', coalesce(err, (select e->>'kind' from jsonb_array_elements(r->'cases') e where e->>'appointment_id' = a_old::text)),
    err is null and exists (select 1 from jsonb_array_elements(r->'cases') e where e->>'appointment_id' = a_old::text and e->>'kind' = 'unknown_old') and (r->'funnel'->>'unknown_old_bookings')::int >= 1);
  -- plain reception: refused
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  set local role authenticated;
  begin r := public.report_social_cases(current_date - 1, current_date, null); err := 'accepted'; exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('S7 plain reception refused', 'refused (no permission)', err, err <> 'accepted');
  -- S9 timing as the manager (authenticated role has an 8 s statement timeout)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm_uid::text, true);
  set local role authenticated;
  t0 := clock_timestamp(); perform public.report_social_cases(current_date - 30, current_date, null); ms30 := (extract(epoch from clock_timestamp() - t0) * 1000)::int;
  t0 := clock_timestamp(); perform public.report_social_cases(current_date - 90, current_date, null); ms90 := (extract(epoch from clock_timestamp() - t0) * 1000)::int;
  reset role;
  insert into dry values ('S9 timing 30 / 90 days', '< 8000 ms each', '30d=' || ms30 || 'ms 90d=' || ms90 || 'ms', ms30 < 8000 and ms90 < 8000);
  select count(*) into n1 from clinic_reception.appointments;
  insert into dry values ('S8 read-only', 'appointments count unchanged', n0 || ' → ' || n1, n0 = n1);
end $t$;
select ok, step, left(actual, 60) actual, left(expected, 40) expected from dry order by ok, step;
rollback;
