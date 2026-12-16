// ci:fast
// 20261214260000 «يوم الشغل» phase 2a — seven reports move from the Cairo calendar date to the work day (04:00 cutoff). PGlite:
//  * the CURRENT definitions are rebuilt from the repo's own statements in migration order (tests/helpers/report-defs-chain.cjs: each
//    original `create function` + every later in-place patch, verbatim); business_day / business_day_cutoff / staff_bd_lo / work_day and
//    the phase-1 tables are the repo's own statements too; the rest is stubbed;
//  * the migration applies (every anchor found the expected number of times), a second apply and an apply without 20261214240000 refused;
//  * per report: a row at 01:30 Cairo on 2026-11-01 lands on the work day 2026-10-31 (and in October for the monthly targets), a row at
//    05:00 stays on 2026-11-01 — except staff productivity payments / collected, which stay on the payment day (owner amendment); over both days together every key / amount is identical before and after; «today» defaults follow
//    business_day(now()) (checked with the cutoff pushed to 24:00 so today's work day ≠ the calendar date);
//  * rollback refused while a later file changed one of the seven, then exact (each text byte-for-byte); re-apply works;
//  * the live dry-run carries the migration body and the rollback body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const chain = require('./helpers/report-defs-chain.cjs');
const MIG = fs.readFileSync('supabase/migrations/20261214260000_business_date_reports_p2a.sql', 'utf8');
const RB = fs.readFileSync('supabase/rollbacks/20261214260000_business_date_reports_p2a.rollback.sql', 'utf8');
{ const L = fs.readFileSync('tests/business-date-p2a-live-rollback.sql', 'utf8');
  assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0], MIG.split('\nbegin;\n')[1].split('\ncommit;')[0], 'live dry-run body == migration body');
  assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0], RB.split('\nbegin;\n')[1].split('\ncommit;')[0], 'live dry-run rollback == rollback body');
  assert(/\nrollback;\s*$/.test(L), 'live dry-run ends with rollback'); }
const id = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SA = id(1), REC = id(2), WS = id(10), BR = id(11), PR = id(20), PAT = id(30), SVC = id(40);
(async () => {
  const db = new PGlite(), q = async (s, p) => (await db.query(s, p)).rows, one = async (s, p) => (await q(s, p))[0];
  const as = a => db.exec(`select set_config('t.me', '${a || ''}', false)`);
  await db.exec(`create role anon; create role authenticated; create schema clinic_reception; create schema clinic_finance;
    create table public.admins(id uuid primary key, user_id uuid, name text, role text, active boolean default true, created_at timestamptz default now());
    create table public.admin_extra_roles(admin_id uuid, role text);
    create function public.my_admin_id() returns uuid language sql stable as $f$select nullif(current_setting('t.me', true), '')::uuid$f$;
    create function public.has_role(r text) returns boolean language sql stable as $f$select exists(select 1 from public.admins where id = public.my_admin_id() and role = r)$f$;
    create function public.is_super() returns boolean language sql stable as $f$select public.has_role('super_admin')$f$;
    create function public.report_require(p text) returns void language sql as $f$select$f$;
    create function public.report_check_period(f date, t date) returns void language sql as $f$select$f$;
    create function public.report_my_doctor_keys() returns setof text language sql stable as $f$select null::text where false$f$;
    create function public.report_target_is_approver() returns boolean language sql stable as $f$select public.is_super()$f$;
    create function public.report_target_can_propose() returns boolean language sql stable as $f$select true$f$;
    create table public.inventory_branches(id uuid primary key, name text, active boolean default true);
    create table clinic_reception.settings(id boolean primary key default true, business_day_cutoff time not null default '04:00');
    insert into clinic_reception.settings default values;
    create table clinic_reception.workspaces(id uuid primary key, mode text, branch_id uuid);
    create table clinic_reception.providers(id uuid primary key, workspace_id uuid, name text, doctor_key text, active boolean default true);
    create table clinic_reception.patients(id uuid primary key, name text, file_no text);
    create table clinic_reception.services(id uuid primary key, name text, department text);
    create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(), workspace_id uuid, provider_id uuid, patient_id uuid, service_id uuid,
      starts_at timestamptz, created_at timestamptz, created_by uuid, status text, arrived_at timestamptz, source text);
    create table clinic_reception.visits(id uuid primary key default gen_random_uuid(), workspace_id uuid, appointment_id uuid, patient_id uuid, opened_at timestamptz,
      opened_by uuid, closed_at timestamptz, status text);
    create table clinic_reception.payments(id uuid primary key default gen_random_uuid(), workspace_id uuid, created_by uuid, amount numeric, created_at timestamptz);
    create table clinic_reception.orders(id uuid primary key default gen_random_uuid(), workspace_id uuid, visit_id uuid, service_id uuid, provider_id uuid, status text,
      price numeric, quantity numeric default 1, discount numeric default 0, created_at timestamptz, completed_at timestamptz);
    create table clinic_reception.order_ext(order_id uuid, referring_doctor_key text, performing_doctor_key text);
    create table clinic_reception.journal(id uuid primary key default gen_random_uuid(), source text, source_id uuid);
    create table clinic_reception.journal_lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
    create table clinic_reception.referral_issues(workspace_id uuid, resolved_at timestamptz);
    create table clinic_reception.attributions(appointment_id uuid, campaign_id text, lead_id uuid);
    create table public.leads(id uuid primary key default gen_random_uuid(), received_at timestamptz, assigned_to uuid, current_status text, branch_id uuid);
    create table public.lead_attempts(id uuid primary key default gen_random_uuid(), lead_id uuid, employee_id uuid, attempt_date timestamptz, result text);
    create table public.meta_ads_daily(day date, spend numeric, leads int, campaign_id text, campaign_name text);
    create table public.report_targets(id uuid primary key default gen_random_uuid(), metric text, period text default 'month', month date, campaign_code text,
      branch_id uuid, admin_id uuid, role text, target numeric, note text default '', status text, proposed_by uuid, approved_by uuid, approved_at timestamptz);
    create table public.report_access_audit(report_code text, actor uuid, before jsonb, after jsonb);
    create table public.report_target_editors(admin_id uuid, added_by uuid);
    create function clinic_finance.is_test(p_type text, p_key text) returns boolean language sql stable as $f$select false$f$;`);
  // the repo's own helpers (verbatim)
  for (const [p, h] of [['20261127340000', 'create function clinic_reception.business_day_cutoff('], ['20261127340000', 'create function clinic_reception.business_day('],
    ['20261201200000', 'create function public.staff_bd_lo('], ['20261119200000', 'create function public.report_workspaces('],
    ['20261214240000', 'create table clinic_finance.business_date_saved_defs('], ['20261214240000', 'create table clinic_finance.business_date_settings('],
    ['20261214240000', 'insert into clinic_finance.business_date_settings(id)'], ['20261214240000', 'create function clinic_finance.work_day(']])
    await db.exec(chain.pick(p, h));
  // stand-in for the shared revenue source (phase 1 already moved it to the work day); carries the line 20261213980000 patches
  await db.exec(`create function public.report_orders(p_from date, p_to date, p_branch uuid) returns table(order_id uuid, visit_id uuid, branch_name text, day date,
      patient_file text, service_name text, specialty text, provider_name text, net numeric, invoiced boolean, package_covered boolean) language sql stable as $f$
  select o.id, o.visit_id, 'الفرع', clinic_finance.work_day(v.opened_at, coalesce(o.completed_at, o.created_at)), pt.file_no, s.name, s.department, pr.name, o.price, false, false
    from clinic_reception.orders o
    join clinic_reception.visits v on v.id = o.visit_id
    join clinic_reception.patients pt on pt.id = v.patient_id
    join clinic_reception.services s on s.id = o.service_id
    join clinic_reception.providers pr on pr.id = o.provider_id
   where o.status = 'completed'
     and clinic_finance.work_day(v.opened_at, coalesce(o.completed_at, o.created_at)) between p_from and p_to
$f$;`);
  const defsBefore = await chain.build(db);
  // the stubs the patched lead parts call
  await db.exec(`create or replace function public.lead_counts_booked(p_lead uuid) returns boolean language sql stable as $f$select exists(select 1 from public.leads where id = p_lead and current_status = 'booked')$f$;`);
  for (const s of chain.SIGS) assert(defsBefore[s].includes("Africa/Cairo')::date"), s + ': the chain gives the calendar-date text');

  // ---------------------------------------------------------------- data: 01:30 and 05:00 Cairo on 2026-11-01
  const N = '2026-11-01T01:30:00+02:00', M = '2026-11-01T05:00:00+02:00';
  await q(`insert into public.admins(id, name, role) values ($1, 'مالك', 'super_admin'), ($2, 'موظفة استقبال', 'reception')`, [SA, REC]);
  await q(`insert into public.inventory_branches values ($1, 'الفرع الرئيسي')`, [BR]);
  await q(`insert into clinic_reception.workspaces values ($1, 'live', $2)`, [WS, BR]);
  await q(`insert into clinic_reception.providers values ($1, $2, 'دكتور تجربة', 'DK1')`, [PR, WS]);
  await q(`insert into clinic_reception.patients values ($1, 'مريض', 'F-1')`, [PAT]);
  await q(`insert into clinic_reception.services values ($1, 'كشف', 'باطنة')`, [SVC]);
  for (const [t, tag] of [[N, 'night'], [M, 'morning']]) {
    const ap = (await one(`insert into clinic_reception.appointments(workspace_id, provider_id, patient_id, service_id, starts_at, created_at, created_by, status, arrived_at, source)
      values ($1, $2, $3, $4, $5, $5, $6, 'completed', $5, 'phone') returning id`, [WS, PR, PAT, SVC, t, REC])).id;
    const v = (await one(`insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_at, opened_by, status) values ($1, $2, $3, $4, $5, 'completed') returning id`, [WS, ap, PAT, t, REC])).id;
    await q(`insert into clinic_reception.payments(workspace_id, created_by, amount, created_at) values ($1, $2, $3, $4)`, [WS, REC, tag === 'night' ? 300 : 500, t]);
    const o = (await one(`insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, status, price, created_at, completed_at) values ($1, $2, $3, $4, 'completed', $5, $6, $6) returning id`, [WS, v, SVC, PR, tag === 'night' ? 300 : 500, t])).id;
    await q(`insert into clinic_reception.order_ext values ($1, 'REF1', 'DK1')`, [o]);
    const j = (await one(`insert into clinic_reception.journal(source, source_id) values ('referral_fee', $1) returning id`, [o])).id;
    await q(`insert into clinic_reception.journal_lines(entry_id, account, credit) values ($1, '2120', $2)`, [j, tag === 'night' ? 30 : 50]);
    const l = (await one(`insert into public.leads(received_at, assigned_to, current_status, branch_id) values ($1, $2, 'booked', $3) returning id`, [t, REC, BR])).id;
    await q(`insert into public.lead_attempts(lead_id, employee_id, attempt_date, result) values ($1, $2, $3::timestamptz + interval '10 minutes', 'answered')`, [l, REC, t]);
    await q(`insert into clinic_reception.attributions values ($1, 'C1', $2)`, [ap, l]);
  }
  await q(`insert into public.meta_ads_daily values ('2026-10-31', 100, 1, 'C1', 'حملة X1'), ('2026-11-01', 100, 1, 'C1', 'حملة X1')`);
  await q(`insert into public.report_targets(metric, month, target, status, proposed_by, approved_by) values ('bookings', '2026-10-01', 10, 'approved', $1, $1), ('bookings', '2026-11-01', 10, 'approved', $1, $1)`, [SA]);

  // ---------------------------------------------------------------- the reports, before / after
  const D0 = '2026-10-31', D1 = '2026-11-01';
  const R = {
    doctor: d => one(`select public.report_doctor_day($1, 'DK1') r`, [d]).then(x => x.r),
    metric: (m, month) => one(`select public.report_metric_actual($1, $2, null, null, null, $3) r`, [m, month, m === 'campaign_cost_per_booking' ? 'X1' : null]).then(x => x.r === null ? null : +x.r),
    tva: month => one(`select public.report_targets_vs_actual($1, null) r`, [month]).then(x => x.r),
    staff: (f, t) => one(`select public.report_staff_productivity($1, $2, null) r`, [f, t]).then(x => x.r),
    referral: (f, t) => one(`select public.report_referral_efficiency($1, $2, null) r`, [f, t]).then(x => x.r),
    unbilled: (f, t) => one(`select public.report_unbilled_services($1, $2, null) r`, [f, t]).then(x => x.r),
  };
  const METRICS = ['bookings', 'new_leads', 'lead_attempts', 'leads_booked', 'lead_first_response_minutes', 'campaign_cost_per_booking'];
  const snap = async () => {
    await as(SA); const s = {};
    for (const d of [D0, D1]) s['doctor ' + d] = await R.doctor(d);
    s.doctorBoth = [...(await R.doctor(D0)).rows, ...(await R.doctor(D1)).rows];
    for (const m of METRICS) for (const mo of ['2026-10-01', '2026-11-01']) s[m + ' ' + mo] = await R.metric(m, mo);
    for (const mo of ['2026-10-01', '2026-11-01']) s['tva ' + mo] = await R.tva(mo);
    for (const [f, t] of [[D0, D0], [D1, D1], [D0, D1]]) { s[`staff ${f} ${t}`] = await R.staff(f, t); s[`referral ${f} ${t}`] = await R.referral(f, t); }
    return s;
  };
  const before = await snap();
  // the old reports: both rows on the calendar day 2026-11-01
  assert.equal(before['doctor ' + D0].totals.patients, 0); assert.equal(before['doctor ' + D1].totals.patients, 2);
  assert.equal(before['bookings 2026-10-01'], 0); assert.equal(before['bookings 2026-11-01'], 2);
  assert.equal(before[`staff ${D0} ${D0}`].rows.length, 0); assert.equal(+before[`staff ${D1} ${D1}`].totals.bookings, 2);
  assert.equal(before[`referral ${D0} ${D0}`].totals.referred, 0); assert.equal(+before[`referral ${D1} ${D1}`].totals.referred, 2);
  // «today» defaults before (cutoff at 24:00: the work day is always the calendar date − 1)
  const cal = (await one(`select (now() at time zone 'Africa/Cairo')::date::text d`)).d;
  await q(`update clinic_reception.settings set business_day_cutoff = '24:00'`);
  const bdNow = (await one(`select clinic_reception.business_day(now())::text d`)).d; assert.notEqual(bdNow, cal, 'fixture: today work day ≠ calendar');
  await as(SA);
  const todayBefore = { doctor: (await one(`select public.report_doctor_day(null, 'DK1') r`)).r.day, tva: (await R.tva(null)).month,
    admin: (await one(`select public.report_targets_admin('list', '{}') r`)).r.month, unbilled: (await R.unbilled(D0, D1)).rows.map(r => r.age_days) };
  await q(`update clinic_reception.settings set business_day_cutoff = '04:00'`);
  assert.equal(todayBefore.doctor, cal); assert.equal(todayBefore.tva, cal.slice(0, 8) + '01'); assert.equal(todayBefore.admin, cal.slice(0, 8) + '01');

  // ---------------------------------------------------------------- apply (guards)
  await db.exec('alter table clinic_finance.business_date_saved_defs rename to bds_hidden');
  await assert.rejects(() => db.exec(MIG), /20261214240000/); await db.exec('rollback');
  await db.exec('alter table clinic_finance.bds_hidden rename to business_date_saved_defs');
  await db.exec(MIG);
  await assert.rejects(() => db.exec(MIG), /تم تطبيق/); await db.exec('rollback');
  assert.equal((await one('select count(*)::int n from clinic_finance.business_date_p2a_saved_defs')).n, 7);
  for (const s of chain.SIGS) {
    const d = (await one('select pg_get_functiondef($1::regprocedure) d', [s])).d;
    const left = d.split("Africa/Cairo')::date").length - 1;
    assert.equal(left, s === 'public.report_staff_productivity(date,date,uuid)' ? 1 : 0, s + ': calendar dates left');
    if (left) assert(d.includes("where (p.created_at at time zone 'Africa/Cairo')::date between p_from and p_to"), 'payments stay on the payment day');
    assert(/staff_bd_lo|business_day\(now\(\)\)|work_day\(v\.opened_at/.test(d), s + ': on the work day');
    assert.equal((await one('select def from clinic_finance.business_date_p2a_saved_defs where sig = $1', [s])).def, defsBefore[s], s + ': old text saved');
  }

  // ---------------------------------------------------------------- after
  const after = await snap();
  // the night row moved to 2026-10-31, the morning row stayed
  const dd0 = after['doctor ' + D0], dd1 = after['doctor ' + D1];
  assert.equal(dd0.totals.patients, 1); assert.equal(dd1.totals.patients, 1);
  assert.equal(dd0.rows[0].time, '01:30'); assert.equal(dd1.rows[0].time, '05:00');
  assert.deepEqual(after.doctorBoth, before.doctorBoth, 'doctor_day: the same rows, only the day changed');
  for (const m of METRICS) {
    if (m === 'lead_first_response_minutes') { assert.equal(after[m + ' 2026-10-01'], 10); assert.equal(after[m + ' 2026-11-01'], 10); assert.equal(before[m + ' 2026-10-01'], null); continue; }
    if (m === 'campaign_cost_per_booking') { assert.equal(before[m + ' 2026-10-01'], null); assert.equal(after[m + ' 2026-10-01'], 100); assert.equal(before[m + ' 2026-11-01'], 50); assert.equal(after[m + ' 2026-11-01'], 100); continue; }
    assert.equal(before[m + ' 2026-10-01'], 0, m); assert.equal(before[m + ' 2026-11-01'], 2, m);
    assert.equal(after[m + ' 2026-10-01'], 1, m + ': night row → October'); assert.equal(after[m + ' 2026-11-01'], 1, m + ': morning row stays');
  }
  assert.equal(+after['tva 2026-10-01'].rows[0].actual, 1); assert.equal(+before['tva 2026-10-01'].rows[0].actual, 0);
  assert.equal(+after['tva 2026-11-01'].rows[0].actual, 1); assert.equal(+before['tva 2026-11-01'].rows[0].actual, 2);
  const s0 = after[`staff ${D0} ${D0}`], s1 = after[`staff ${D1} ${D1}`];
  // payments / collected stay on the payment (calendar) day (owner amendment): both payments still on 2026-11-01
  for (const [k, v0, v1] of [['bookings', 1, 1], ['visits_opened', 1, 1], ['payments', 0, 2], ['collected', 0, 800], ['lead_attempts', 1, 1], ['leads_assigned', 1, 1], ['leads_booked', 1, 1]]) {
    assert.equal(+s0.totals[k], v0, 'staff ' + k + ' on 2026-10-31'); assert.equal(+s1.totals[k], v1, 'staff ' + k + ' on 2026-11-01');
  }
  assert.deepEqual(after[`staff ${D0} ${D1}`], before[`staff ${D0} ${D1}`], 'staff productivity over both days: every key identical');
  for (const k of ['payments', 'collected']) for (const d of [D0, D1]) assert.equal(after[`staff ${d} ${d}`].totals[k], before[`staff ${d} ${d}`].totals[k], 'staff ' + k + ' unchanged on ' + d);
  const r0 = after[`referral ${D0} ${D0}`], r1 = after[`referral ${D1} ${D1}`];
  assert.equal(+r0.totals.referred, 1); assert.equal(+r0.totals.revenue, 300); assert.equal(+r0.totals.referral_fees, 30);
  assert.equal(+r1.totals.referred, 1); assert.equal(+r1.totals.revenue, 500); assert.equal(+r1.totals.referral_fees, 50);
  assert.deepEqual(after[`referral ${D0} ${D1}`], before[`referral ${D0} ${D1}`], 'referral over both days: every key identical');
  // «today» defaults after (same cutoff trick)
  await q(`update clinic_reception.settings set business_day_cutoff = '24:00'`); await as(SA);
  assert.equal((await one(`select public.report_doctor_day(null, 'DK1') r`)).r.day, bdNow, 'doctor_day today = business_day(now())');
  assert.equal((await R.tva(null)).month, bdNow.slice(0, 8) + '01', 'targets vs actual default month');
  assert.equal((await one(`select public.report_targets_admin('list', '{}') r`)).r.month, bdNow.slice(0, 8) + '01', 'targets admin default month');
  const ub = await R.unbilled(D0, D1);
  assert.deepEqual(ub.rows.map(r => r.age_days), todayBefore.unbilled.map(a => a - 1), 'unbilled age_days counted from today\'s work day');
  await q(`update clinic_reception.settings set business_day_cutoff = '04:00'`);

  // ---------------------------------------------------------------- rollback
  await db.exec(`do $x$ begin execute replace(pg_get_functiondef('public.report_unbilled_services(date,date,uuid)'::regprocedure), 'declare v jsonb;', 'declare v jsonb; -- later file'); end $x$`);
  await assert.rejects(() => db.exec(RB), /اتغيّرت بعد 20261214260000/); await db.exec('rollback');
  await db.exec(`do $x$ begin execute replace(pg_get_functiondef('public.report_unbilled_services(date,date,uuid)'::regprocedure), 'declare v jsonb; -- later file', 'declare v jsonb;'); end $x$`);
  await db.exec(RB);
  for (const s of chain.SIGS) assert.equal((await one('select pg_get_functiondef($1::regprocedure) d', [s])).d, defsBefore[s], 'restored byte-for-byte: ' + s);
  assert.equal((await one(`select to_regclass('clinic_finance.business_date_p2a_saved_defs') r`)).r, null);
  await assert.rejects(() => db.exec(RB), /مش متطبّق/); await db.exec('rollback');
  assert.deepEqual(await snap(), before, 'after the rollback every report is as before');
  // the live dry-run itself, here (a signed-in caller via auth.uid(); rows inside its last-30-days window: a night + a morning visit)
  await db.exec(`create schema auth; create table auth.users(id uuid primary key); alter table public.admins add column email text; alter table public.admins alter column id set default gen_random_uuid();
    create function auth.uid() returns uuid language sql stable as $f$select nullif(coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''),
      nullif(current_setting('request.jwt.claims', true), '')::jsonb->>'sub'), '')::uuid$f$;
    create or replace function public.my_admin_id() returns uuid language sql stable as $f$select coalesce(nullif(current_setting('t.me', true), '')::uuid,
      (select id from public.admins where user_id = auth.uid() and active limit 1))$f$;`);
  await as('');
  for (const h of [3, 7]) {   // yesterday's calendar date at 03:00 / 07:00 Cairo
    const t = (await one(`select ((now() at time zone 'Africa/Cairo')::date - 2 + time '0${h}:00') at time zone 'Africa/Cairo' t`)).t;
    const ap = (await one(`insert into clinic_reception.appointments(workspace_id, provider_id, patient_id, service_id, starts_at, created_at, created_by, status, source)
      values ($1, $2, $3, $4, $5, $5, $6, 'completed', 'phone') returning id`, [WS, PR, PAT, SVC, t, REC])).id;
    await q(`insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_at, opened_by) values ($1, $2, $3, $4, $5)`, [WS, ap, PAT, t, REC]);
    await q(`insert into public.leads(received_at, assigned_to, current_status) values ($1, $2, 'new')`, [t, REC]);
    await q(`insert into clinic_reception.payments(workspace_id, created_by, amount, created_at) values ($1, $2, 100, $3)`, [WS, REC, t]);
  }
  const live = await db.exec(fs.readFileSync('tests/business-date-p2a-live-rollback.sql', 'utf8'));
  const res = live.flatMap(r => r.rows || []), fin = res.find(r => r.chk === '999 all checks');
  assert(fin && fin.ok === true, 'live dry-run in PGlite: ' + JSON.stringify(res.filter(r => r.ok === false || r.chk === '999 all checks')));
  assert.equal(res.filter(r => typeof r.n === 'number' && 'ok' in r).length, 17, 'exactly 17 live checks');
  assert(res.some(r => r.chk && r.chk.startsWith('10 ') && /→/.test(r.detail) && !/nothing/.test(r.detail)), 'live check 10 compared a real day');
  assert.equal((await one(`select to_regclass('clinic_finance.business_date_p2a_saved_defs') r`)).r, null, 'the live dry-run left nothing');
  await db.exec(MIG);   // re-apply after the rollback works
  assert.equal((await one('select count(*)::int n from clinic_finance.business_date_p2a_saved_defs')).n, 7);
  console.log('business-date-p2a-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
