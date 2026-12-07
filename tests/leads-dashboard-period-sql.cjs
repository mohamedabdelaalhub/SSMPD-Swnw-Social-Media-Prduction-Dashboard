// ci:fast
// 20261205320000 public.leads_dashboard_kpis (owner 2026-12-04 «عايز الارقام والمؤشرات دي تتحدث حسب اختياري للفترة»), PGlite:
// business-day window (Cairo, 04:00 cutoff), open = created in the period and still open, closed = closed in the period (last
// lead_status_log move, creation time without a log), booked = lead_counts_booked with the booking day in the period (first
// lead-sourced live booking, else booking_date), status / source of leads created in the period, manual invoices by upload time
// (amounts only for money roles), readers = leads grant or money role (42501 otherwise), open-ended periods, bad range refused,
// read-only, rollback + re-apply, live test carries the body.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { PGlite } = require('@electric-sql/pglite');
const ROOT = path.join(__dirname, '..');
const M = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261205320000_leads_dashboard_period.sql'), 'utf8');
const RB = fs.readFileSync(path.join(ROOT, 'supabase/rollbacks/20261205320000_leads_dashboard_period.rollback.sql'), 'utf8');
const LIVE = fs.readFileSync(path.join(ROOT, 'tests/leads-dashboard-period-live-rollback.sql'), 'utf8');
const U = n => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create schema clinic_reception;
    create table public.admins(id uuid primary key, role text, active boolean default true, name text, has_leads_archive_access boolean default false);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create table public.leads(id uuid primary key, current_status text, acquisition_type text, created_at timestamptz, received_at timestamptz default now(), booking_date date, booked_by uuid, requested_department text);
    create table public.lead_status_log(lead_id uuid, new_status text, changed_at timestamptz);
    create table public.lead_invoices(id uuid primary key default gen_random_uuid(), lead_id uuid, amount numeric, uploaded_at timestamptz);
    create table clinic_reception.workspaces(id uuid primary key, mode text);
    create table clinic_reception.appointments(id uuid primary key, workspace_id uuid, status text, created_at timestamptz);
    create table clinic_reception.attributions(appointment_id uuid primary key, lead_id uuid);
    create function clinic_reception.business_day_cutoff() returns time language sql stable as $$ select time '04:00' $$;
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('t.me', true), '')::uuid $$;
    create function public.has_role_for(a uuid, r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = a and role = r) or exists (select 1 from public.admin_extra_roles where admin_id = a and role = r) $$;
    create function public.has_leads_archive_grant() returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and has_leads_archive_access) $$;
    create function clinic_reception.lead_sourced(a uuid) returns boolean language sql stable as $$ select a <> '${U(399)}'::uuid $$;
    create function public.lead_counts_booked(l uuid) returns boolean language sql stable as $$ select l in ('${U(101)}', '${U(102)}', '${U(103)}', '${U(104)}') $$;
    insert into public.admins(id, role, name, has_leads_archive_access) values ('${U(1)}', 'super_admin', 'مالك', false), ('${U(2)}', 'customer_service', 'سارة', true), ('${U(3)}', 'customer_service', 'بدون', false), ('${U(4)}', 'nursing', 'محاسب', false), ('${U(5)}', 'designer', 'مصمم', false);
    insert into public.admin_extra_roles values ('${U(4)}', 'accountant');
    insert into clinic_reception.workspaces values ('${U(10)}', 'live'), ('${U(11)}', 'trial');
    -- business day 2026-12-03 = [2026-12-03 04:00, 2026-12-04 04:00) Cairo = [02:00Z, 02:00Z next day)
    insert into public.leads(id, current_status, acquisition_type, created_at, booking_date, booked_by, requested_department) values
      ('${U(101)}', 'booked_on_system', 'ad',      '2026-12-03 10:00+02', null, '${U(2)}', 'الليزر'),   -- open, booked via link created 12-03
      ('${U(102)}', 'service_done',     'organic', '2026-12-02 10:00+02', '2026-12-03', '${U(2)}', null), -- closed 12-03 (log), booked via booking_date 12-03 (no live link)
      ('${U(103)}', 'in_progress',      null,      '2026-12-04 03:30+02', null, null, null),            -- 03:30 on the 4th = business day 12-03; booked via link on 12-05
      ('${U(104)}', 'service_done',     'ad',      '2026-11-20 10:00+02', '2026-11-21', null, null),    -- closed 11-25, booked 11-21
      ('${U(105)}', 'rejected',         'ad',      '2026-12-03 11:00+02', null, null, null),            -- no log → closed at creation (12-03)
      ('${U(106)}', 'new',              'organic', '2026-12-04 04:30+02', null, null, null);            -- business day 12-04
    insert into public.lead_status_log values ('${U(102)}', 'service_done', '2026-12-03 20:00+02'), ('${U(104)}', 'no_response', '2026-11-22 10:00+02'), ('${U(104)}', 'service_done', '2026-11-25 10:00+02');
    insert into clinic_reception.appointments values ('${U(301)}', '${U(10)}', 'booked', '2026-12-03 12:00+02'), ('${U(303)}', '${U(10)}', 'arrived', '2026-12-05 12:00+02'),
      ('${U(398)}', '${U(11)}', 'booked', '2026-11-01 12:00+02'), ('${U(399)}', '${U(10)}', 'booked', '2026-11-01 12:00+02'), ('${U(302)}', '${U(10)}', 'cancelled', '2026-11-02 12:00+02');
    insert into clinic_reception.attributions values ('${U(301)}', '${U(101)}'), ('${U(303)}', '${U(103)}'), ('${U(398)}', '${U(101)}'), ('${U(399)}', '${U(101)}'), ('${U(302)}', '${U(102)}');
    insert into public.lead_invoices(lead_id, amount, uploaded_at) values ('${U(101)}', 500, '2026-12-03 23:00+02'), ('${U(102)}', 1200, '2026-12-04 03:59+02'), ('${U(104)}', 300, '2026-12-04 04:00+02');`);
  await db.exec(M);
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const k = async (me, from, to) => { await db.exec(`select set_config('t.me', '${me ? U(me) : ''}', false)`); return (await db.query('select public.leads_dashboard_kpis($1::date, $2::date) r', [from, to])).rows[0].r; };
  const day = await k(1, '2026-12-03', '2026-12-03');
  assert.deepEqual([day.open, day.closed, day.booked], [2, 2, 2], 'business day 12-03: open 101+103, closed 102+105, booked 101+102');
  assert.deepEqual(day.by_status, { booked_on_system: 1, in_progress: 1, rejected: 1 });
  assert.deepEqual(day.by_acquisition_type, { organic: 0, ad: 2, unknown: 1 });
  assert.deepEqual([day.invoices_count, Number(day.total_income), day.money_hidden], [2, 1700, false], 'invoices 23:00 and 03:59 count, 04:00 is the next day');
  assert.deepEqual(day.income_by_employee.map(e => [e.employee_name, e.invoices_count, Number(e.total)]), [['سارة', 2, 1700]]);
  assert.deepEqual(day.income_by_department.map(e => [e.department, e.invoices_count]).sort(), [['الليزر', 1], ['غير محدد', 1]]);
  assert.equal(day.business_day_cutoff, '04:00');
  const next = await k(1, '2026-12-04', '2026-12-05');
  assert.deepEqual([next.open, next.closed, next.booked, next.invoices_count], [1, 0, 1, 1], '12-04..05: open 106, booked 103 (link 12-05), invoice at 04:00');
  const nov = await k(1, '2026-11-01', '2026-11-30');
  assert.deepEqual([nov.open, nov.closed, nov.booked], [0, 1, 1], 'Nov: 104 closed 11-25 + booked 11-21; 101 not booked in Nov (trial / not lead-sourced / cancelled links ignored)');
  const all = await k(1, null, null);
  assert.deepEqual([all.open, all.closed, all.booked, all.invoices_count], [3, 3, 4, 3], 'open-ended');
  assert.deepEqual([(await k(1, '2026-12-04', null)).open, (await k(1, null, '2026-12-02')).closed], [1, 1], 'one-sided periods');
  // readers: leads grant (counts only), accountant extra role (money), others refused
  const cs = await k(2, '2026-12-03', '2026-12-03');
  assert.deepEqual([cs.money_hidden, cs.total_income, cs.invoices_count, cs.income_by_employee[0].total], [true, null, 2, null], 'grant without money role: counts only');
  assert.equal(Number((await k(4, '2026-12-03', '2026-12-03')).total_income), 1700, 'accountant (extra role) sees amounts');
  for (const me of [3, 5, null]) await assert.rejects(() => k(me, '2026-12-03', '2026-12-03'), e => e.code === '42501', 'refused ' + me);
  await assert.rejects(() => k(1, '2026-12-05', '2026-12-01'), e => e.code === '22023');
  await db.exec('set role anon'); await assert.rejects(() => db.query("select public.leads_dashboard_kpis(null, null)"), /permission denied/); await db.exec('reset role');
  assert.equal((await db.query('select count(*)::int n from public.lead_status_log')).rows[0].n, 3, 'nothing written');
  await db.exec(RB);
  assert.equal((await db.query("select to_regprocedure('public.leads_dashboard_kpis(date,date)') r")).rows[0].r, null);
  await db.exec(M);
  const body = M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('commit;'));
  assert.ok(LIVE.includes(body.trim()), 'live test carries the migration body');
  assert.match(LIVE.trim(), /rollback;$/);
  console.log('PASS leads_dashboard_kpis: business-day window (04:00), open / closed / booked / status / source / invoices on the period, booking day = first lead-sourced live booking else booking_date, open-ended + one-sided periods, amounts only for money roles (extra roles too), grant = counts only, 42501 for others, bad range refused, read-only, rollback + re-apply.');
})().catch(e => { console.error(e); process.exit(1); });
