// ci:fast
// 20261205300000 lead KPIs (owner 2026-12-04, old leads, PR 2/2). PGlite with the real 20261205290000 + this migration:
//  * lead_counts_booked / lead_counts_attended: lead-sourced live booking → yes; only non-lead-sourced links (auto, no CS contact)
//    → no; no link → old status / booking-number rule ONLY with a real CS contact; cancelled / trial bookings ignored.
//  * every KPI function is patched in place by exact anchors: stand-ins carrying the same anchor text as the live definitions
//    change their numbers as expected; a missing / doubled anchor refuses the whole migration; rollback restores every
//    definition byte-for-byte and drops the helpers; the live-rollback test carries both bodies.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { PGlite } = require('@electric-sql/pglite');
const ROOT = path.join(__dirname, '..');
const M1 = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261205290000_patient_reception_visits.sql'), 'utf8');
const M = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261205300000_lead_kpis_linked_only.sql'), 'utf8');
const RB = fs.readFileSync(path.join(ROOT, 'supabase/rollbacks/20261205300000_lead_kpis_linked_only.rollback.sql'), 'utf8');
const LIVE = fs.readFileSync(path.join(ROOT, 'tests/lead-kpis-linked-only-live-rollback.sql'), 'utf8');
const U = n => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
const S = "'booked', 'booked_on_system', 'service_done'";
// stand-ins: same signatures, bodies carry the exact live anchors and return a number we can check
const STANDINS = `
create function public.report_metric_actual(p_metric text, p_month date, p_branch uuid, p_admin uuid, p_role text, p_campaign text default null) returns numeric
language plpgsql stable as $$ declare v numeric; begin
  select count(*) into v from public.leads l where true
       and l.current_status in (${S})
       and (p_admin is null or l.assigned_to = p_admin);
  return v; end $$;
create function public.report_staff_productivity(p_from date, p_to date, p_branch uuid default null) returns jsonb language sql stable as $$
  with lb as (select assigned_to id, count(*) assigned, count(*) filter (where current_status in (${S})) booked
           from public.leads group by assigned_to)
  select jsonb_build_object('booked', (select sum(booked) from lb)) $$;
create function public.report_lead_response(p_from date, p_to date, p_branch uuid default null) returns jsonb language sql stable as $$
  with x as (select l.id, l.source, l.current_status from public.leads l)
  select jsonb_build_object('a', (select count(*) filter (where x.current_status in (${S})) from x),
    'b', (select count(*) filter (where current_status in (${S})) from x),
    'c', (select count(*) filter (where current_status in (${S})) from x)) $$;
create function public.ads_roi_by_campaign(p_from date default null, p_to date default null) returns table(booked_leads bigint, attended_leads bigint)
language sql stable security invoker as $$
  with lead_c as (
    select l.id as lead_id,
           (l.current_status in ('booked_on_system','service_done')
              or l.booking_date is not null or l.booking_reference is not null) as booked,
           (l.current_status = 'service_done') as attended,
           0 as amt
    from public.leads l)
  select count(*) filter (where booked), count(*) filter (where attended) from lead_c $$;
create function public.business_owner_snapshot(p_period text default 'week') returns jsonb language plpgsql stable as $$ declare from_ts timestamptz := '2000-01-01'; begin
  return jsonb_build_object('leads',jsonb_build_object('booked',(select count(*) from public.leads where received_at>=from_ts and (booking_date is not null or booking_reference is not null)))); end $$;
create function public.lead_booking_funnel(p_from date, p_to date) returns jsonb language sql stable as $$
  select to_jsonb(count(*)) from public.leads l join lateral (select a.id from clinic_reception.attributions t join clinic_reception.appointments a on a.id = t.appointment_id
               where t.lead_id = l.id and a.status not in ('cancelled') limit 1) bk on true $$;
create function public.lead_booking_funnel_by(p_from date, p_to date, p_group text default 'agent') returns jsonb language sql stable as $$
  select to_jsonb(count(*)) from public.leads l join lateral (select a.id from clinic_reception.attributions t join clinic_reception.appointments a on a.id = t.appointment_id
               where t.lead_id = l.id and a.status not in ('cancelled') limit 1) bk on true $$;
create function clinic_reception.lead_revenue_rows(p_from date, p_to date) returns bigint language sql stable as $$
  select count(*) from clinic_reception.attributions t where t.lead_id is not null $$;
create function clinic_reception.lead_supply_rows(p_from date, p_to date) returns bigint language sql stable as $$
  select count(*) from clinic_reception.attributions t where t.lead_id is not null $$;
create function public.lead_revenue_summary(p_from date default null, p_to date default null, p_group text default 'agent') returns bigint language sql stable as $$
  select count(*) from clinic_reception.attributions t where t.lead_id is not null $$;
create function public.report_daily_flash(p_day date default null, p_branch uuid default null) returns bigint language sql stable as $$
  select count(*) from clinic_reception.attributions t join clinic_reception.appointments a on a.id = t.appointment_id
   where t.lead_id is not null and coalesce(a.source, '') <> 'sandbox' $$;`;
async function base() {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create schema clinic_reception;
    create table public.admins(id uuid primary key, user_id uuid, role text, active boolean default true, name text, email text);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create table public.leads(id uuid primary key, booked_by uuid, assigned_to uuid, current_status text, booking_date date, booking_reference text, received_at timestamptz default now(), source text);
    create table public.lead_attempts(id uuid primary key default gen_random_uuid(), lead_id uuid, employee_id uuid, attempt_date timestamptz default now(), result text, notes text);
    create table clinic_reception.workspaces(id uuid primary key, mode text);
    create table clinic_reception.patients(id uuid primary key, workspace_id uuid, patient_id uuid);
    create table clinic_reception.providers(id uuid primary key, name text);
    create table clinic_reception.services(id uuid primary key, name text);
    create table clinic_reception.appointments(id uuid primary key, workspace_id uuid, patient_id uuid, provider_id uuid, service_id uuid, starts_at timestamptz, status text, source text default 'unknown', created_by uuid, created_at timestamptz);
    create table clinic_reception.visits(appointment_id uuid, visit_no bigint);
    create table clinic_reception.attributions(appointment_id uuid primary key, lead_id uuid, snapshot jsonb default '{}');
    create function public.has_archive_access() returns boolean language sql stable as $$ select false $$;
    create function public.has_archive_review_access() returns boolean language sql stable as $$ select false $$;
    create function public.can_access_leads() returns boolean language sql stable as $$ select false $$;
    create function public.is_assigned_doctor_for_patient(p uuid) returns boolean language sql stable as $$ select false $$;
    create function clinic_reception.lead_booking_agent(p uuid) returns uuid language sql stable as $$ select null::uuid $$;
    insert into public.admins(id, role, name) values ('${U(1)}', 'customer_service', 'cs'), ('${U(2)}', 'reception', 'rx');
    insert into clinic_reception.workspaces values ('${U(10)}', 'live'), ('${U(11)}', 'trial');` + STANDINS);
  await db.exec(M1);
  // leads: 201 CS-booked (manual link, arrived); 202 auto-linked + CS call before (booked); 203 auto-linked, no CS (service_done — an «old» one);
  // 204 no link, status booked + CS contact (legacy, counts); 205 no link, service_done, only reception contact (does not count);
  // 206 no link, booking_reference by hand + CS contact (counts as booked, not attended); 207 linked only to a cancelled booking + CS (falls back to legacy: status new → no);
  // 208 linked only in the trial workspace, status booked_on_system, no CS (no)
  await db.exec(`insert into public.leads(id, current_status, booking_reference, booking_date) values ('${U(201)}', 'service_done', null, null), ('${U(202)}', 'booked_on_system', null, null),
      ('${U(203)}', 'service_done', null, null), ('${U(204)}', 'booked', null, '2026-10-01'), ('${U(205)}', 'service_done', null, '2026-10-05'), ('${U(206)}', 'in_progress', 'MASA-1', '2026-09-20'),
      ('${U(207)}', 'new', null, null), ('${U(208)}', 'booked_on_system', null, null), ('${U(209)}', 'service_done', null, '2026-10-03'), ('${U(210)}', 'booked', null, null);
    insert into public.lead_attempts(lead_id, employee_id, attempt_date, notes) values ('${U(202)}', '${U(1)}', '2026-10-01', 'كلمته'), ('${U(204)}', '${U(1)}', '2026-10-01', 'كلمته'),
      ('${U(205)}', '${U(2)}', '2026-10-01', 'الاستقبال كلمه'), ('${U(206)}', '${U(1)}', '2026-10-01', 'كلمته'), ('${U(207)}', '${U(1)}', '2026-10-01', 'كلمته'), ('${U(209)}', '${U(1)}', '2026-10-03 22:30+02', 'كلمته يوم الحجز بالليل'), ('${U(210)}', '${U(1)}', '2026-10-01', 'كلمته'),
      ('${U(203)}', '${U(1)}', '2026-10-01', 'حجز تلقائي من الاستقبال: …');
    insert into clinic_reception.appointments(id, workspace_id, status, created_at) values ('${U(301)}', '${U(10)}', 'arrived', '2026-10-02'), ('${U(302)}', '${U(10)}', 'booked', '2026-10-02'),
      ('${U(303)}', '${U(10)}', 'completed', '2026-10-02'), ('${U(307)}', '${U(10)}', 'cancelled', '2026-10-02'), ('${U(308)}', '${U(11)}', 'booked', '2026-10-02');
    insert into clinic_reception.attributions values ('${U(301)}', '${U(201)}', '{}'), ('${U(302)}', '${U(202)}', '{"auto":"true"}'), ('${U(303)}', '${U(203)}', '{"auto":"true"}'),
      ('${U(307)}', '${U(207)}', '{}'), ('${U(308)}', '${U(208)}', '{}');`);
  return db;
}
const FNS = ['public.report_metric_actual(text,date,uuid,uuid,text,text)', 'public.report_staff_productivity(date,date,uuid)', 'public.report_lead_response(date,date,uuid)',
  'public.ads_roi_by_campaign(date,date)', 'public.business_owner_snapshot(text)', 'public.lead_booking_funnel(date,date)', 'public.lead_booking_funnel_by(date,date,text)',
  'clinic_reception.lead_revenue_rows(date,date)', 'clinic_reception.lead_supply_rows(date,date)', 'public.lead_revenue_summary(date,date,text)', 'public.report_daily_flash(date,uuid)'];
(async () => {
  const db = await base();
  const q = async s => (await db.query(s)).rows[0];
  const nums = async () => ({
    metric: Number((await q("select public.report_metric_actual('leads_booked', current_date, null, null, null) r")).r),
    staff: Number((await q('select public.report_staff_productivity(null, null) r')).r.booked),
    resp: (await q('select public.report_lead_response(null, null) r')).r,
    ads: await q('select booked_leads::int b, attended_leads::int a from public.ads_roi_by_campaign()'),
    bos: Number((await q("select public.business_owner_snapshot() r")).r.leads.booked),
    funnel: Number((await q('select public.lead_booking_funnel(null, null) r')).r), funnelBy: Number((await q('select public.lead_booking_funnel_by(null, null) r')).r),
    rev: Number((await q('select clinic_reception.lead_revenue_rows(null, null) r')).r), sup: Number((await q('select clinic_reception.lead_supply_rows(null, null) r')).r),
    sum: Number((await q('select public.lead_revenue_summary() r')).r), flash: Number((await q('select public.report_daily_flash() r')).r)
  });
  const defs = async () => Object.fromEntries(await Promise.all(FNS.map(async f => [f, (await q(`select pg_get_functiondef('${f}'::regprocedure) d`)).d])));
  const before = await nums(), d0 = await defs();
  assert.deepEqual(before, { metric: 8, staff: 8, resp: { a: 8, b: 8, c: 8 }, ads: { b: 8, a: 4 }, bos: 4, funnel: 4, funnelBy: 4, rev: 5, sup: 5, sum: 5, flash: 5 });
  await db.exec(M);
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const yes = async (fn, id) => (await q(`select public.${fn}('${U(id)}') r`)).r;
  const booked = {}, att = {};
  for (const id of [201, 202, 203, 204, 205, 206, 207, 208, 209, 210]) { booked[id] = await yes('lead_counts_booked', id); att[id] = await yes('lead_counts_attended', id); }
  // (ج): no link → only with a CS contact on/before the booking date (Cairo day): 204 yes (same day), 209 yes (22:30 on the booking day),
  // 206 no (CS only after the booking date), 210 no (no booking date), 205 no (reception contact only)
  assert.deepEqual(booked, { 201: true, 202: true, 203: false, 204: true, 205: false, 206: false, 207: false, 208: false, 209: true, 210: false });
  assert.deepEqual(att, { 201: true, 202: false, 203: false, 204: false, 205: false, 206: false, 207: false, 208: false, 209: true, 210: false });
  const after = await nums();
  // booked: 201, 202, 204, 209 = 4; attended 201, 209 = 2; links: lead-sourced 201 + 202 (+ cancelled 207 and trial 208 are not auto → still lead-sourced links)
  assert.deepEqual(after, { metric: 4, staff: 4, resp: { a: 4, b: 4, c: 4 }, ads: { b: 4, a: 2 }, bos: 4, funnel: 3, funnelBy: 3, rev: 4, sup: 4, sum: 4, flash: 4 });
  // the old service_done lead closed by reception with no CS contact (203) and the reception-only one (205) no longer count
  assert.equal(booked[203] || att[203] || booked[205] || att[205], false);
  // owner switch (main chat 7): legacy leads with no linked booking never count → only the linked lead-sourced ones (201, 202)
  await db.exec("create or replace function clinic_reception.lead_legacy_on() returns boolean language sql stable as $$ select false $$");
  const off = {}; for (const id of [201, 202, 203, 204, 205, 206, 207, 208, 209, 210]) off[id] = await yes('lead_counts_booked', id);
  assert.deepEqual(off, { 201: true, 202: true, 203: false, 204: false, 205: false, 206: false, 207: false, 208: false, 209: false, 210: false }, 'legacy off');
  assert.equal(Number((await q('select public.report_staff_productivity(null, null) r')).r.booked), 2, 'report follows the switch');
  await db.exec("create or replace function clinic_reception.lead_legacy_on() returns boolean language sql stable as $$ select true $$");
  assert.deepEqual(await nums(), after, 'switch back on');
  // invoker report + client grants
  await db.exec('set role authenticated');
  assert.equal(typeof (await q(`select public.lead_counts_booked('${U(201)}') r`)).r, 'boolean');
  await db.exec('reset role'); await db.exec('set role anon');
  await assert.rejects(() => q(`select public.lead_counts_booked('${U(201)}') r`), /permission denied/); await db.exec('reset role');
  // rollback: every definition back byte-for-byte, helpers gone, numbers as before; re-apply works
  await db.exec(RB);
  const d1 = await defs(); for (const f of FNS) assert.equal(d1[f], d0[f], 'restored ' + f);
  assert.equal((await q("select to_regprocedure('public.lead_counts_booked(uuid)') r")).r, null);
  assert.equal((await q("select to_regprocedure('clinic_reception.lead_legacy_on()') r")).r, null, 'switch dropped');
  assert.deepEqual(await nums(), before);
  await db.exec(M); assert.deepEqual(await nums(), after);
  // a changed live definition refuses the whole migration (nothing half-applied)
  const db2 = await base();
  await db2.exec(`create or replace function public.report_daily_flash(p_day date default null, p_branch uuid default null) returns bigint language sql stable as $$ select 0::bigint $$`);
  await assert.rejects(() => db2.exec(M), /مقطع 1 من .*report_daily_flash.* موجود 0 مرة/);
  await db2.exec('rollback');
  assert.equal((await db2.query("select to_regprocedure('public.lead_counts_booked(uuid)') r")).rows[0].r, null, 'nothing half-applied');
  // the live test carries the migration and the rollback bodies
  const body = M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('commit;'));
  assert.ok(LIVE.includes(body.trim()), 'live test carries the migration body');
  const rbody = RB.slice(RB.indexOf('begin;\n') + 7, RB.lastIndexOf('commit;'));
  assert.ok(LIVE.includes(rbody.trim()), 'live test carries the rollback body');
  assert.match(LIVE.trim(), /rollback;$/);
  console.log('PASS lead KPIs linked-only: lead_counts_booked / attended (lead-sourced link, auto without CS = no, legacy status only with a real CS contact on/before the booking date (ج), cancelled / trial ignored); all 11 KPI functions patched by exact anchors (numbers 6→4 etc.), a changed definition refuses everything, rollback restores every definition byte-for-byte, re-apply, live test carries both bodies.');
})().catch(e => { console.error(e); process.exit(1); });
