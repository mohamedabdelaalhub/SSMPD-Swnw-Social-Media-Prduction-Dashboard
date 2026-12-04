// ci:fast
// 20261205330000 «الفواتير المسجّلة يدويًا» never «غير معروف / غير محدد» when the system knows (owner 2026-12-04 «عايز الاتنين
// يبقوا ظاهرين» / «تمام» / «موافق بس يبقي بدون تعارض»). PGlite on top of the real 20261205320000:
//  * lead_text_fold / lead_service_department: exact live-catalog name → its department; keyword root → the live catalog department
//    with that root, else the root label; trial catalog ignored; nothing → null;
//  * lead_invoice_employee: booked_by, else the last REAL customer-service attempt (system lines / non-CS ignored), else assigned_to;
//  * BEFORE INSERT trigger: uploader's department kept, else requested_department, else the service name; credited_to filled;
//  * leads_dashboard_kpis groups by credited_to with «رفعها» names and by the invoice department;
//  * the backfill fills ONLY null new columns (no lead touched, a set value kept) and ends in ROLLBACK;
//  * rollback restores the dashboard definition byte-for-byte and drops the columns; the live test carries the body.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { PGlite } = require('@electric-sql/pglite');
const ROOT = path.join(__dirname, '..');
const M0 = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261205320000_leads_dashboard_period.sql'), 'utf8');
const M = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261205330000_lead_invoices_department.sql'), 'utf8');
const RB = fs.readFileSync(path.join(ROOT, 'supabase/rollbacks/20261205330000_lead_invoices_department.rollback.sql'), 'utf8');
const BF = fs.readFileSync(path.join(ROOT, 'supabase/backfills/20261205330000_lead_invoices_department_backfill.sql'), 'utf8');
const LIVE = fs.readFileSync(path.join(ROOT, 'tests/lead-invoices-department-live-rollback.sql'), 'utf8');
const U = n => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create schema clinic_reception;
    create table public.admins(id uuid primary key, role text, active boolean default true, name text, has_leads_archive_access boolean default false);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create table public.leads(id uuid primary key, current_status text default 'service_done', acquisition_type text, created_at timestamptz default now(), received_at timestamptz default now(), booking_date date, booked_by uuid, assigned_to uuid, requested_department text);
    create table public.lead_status_log(lead_id uuid, new_status text, changed_at timestamptz);
    create table public.lead_attempts(id uuid primary key default gen_random_uuid(), lead_id uuid, employee_id uuid, attempt_date timestamptz default now(), result text, notes text);
    create table public.lead_invoices(id uuid primary key default gen_random_uuid(), lead_id uuid, amount numeric, service_name text, uploaded_by uuid, uploaded_at timestamptz default now());
    create table clinic_reception.workspaces(id uuid primary key, mode text);
    create table clinic_reception.services(id uuid primary key default gen_random_uuid(), workspace_id uuid, name text, department text);
    create table clinic_reception.appointments(id uuid primary key, workspace_id uuid, status text, created_at timestamptz);
    create table clinic_reception.attributions(appointment_id uuid primary key, lead_id uuid);
    create function clinic_reception.business_day_cutoff() returns time language sql stable as $$ select time '04:00' $$;
    create function public.my_admin_id() returns uuid language sql stable as $$ select '${U(1)}'::uuid $$;
    create function public.has_role_for(a uuid, r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = a and role = r) $$;
    create function public.has_leads_archive_grant() returns boolean language sql stable as $$ select false $$;
    create function clinic_reception.lead_sourced(a uuid) returns boolean language sql stable as $$ select true $$;
    create function public.lead_counts_booked(l uuid) returns boolean language sql stable as $$ select false $$;
    insert into public.admins(id, role, name) values ('${U(1)}', 'super_admin', 'مالك'), ('${U(2)}', 'customer_service', 'سارة'), ('${U(3)}', 'page_manager', 'مسؤول الصفحات'), ('${U(4)}', 'reception', 'مازن'), ('${U(5)}', 'nursing', 'إيمان');
    insert into public.admin_extra_roles values ('${U(5)}', 'customer_service');
    insert into clinic_reception.workspaces values ('${U(10)}', 'live'), ('${U(11)}', 'trial');
    insert into clinic_reception.services(workspace_id, name, department) values ('${U(10)}', 'كشف باطنة', 'الباطنة العامة'), ('${U(10)}', 'جلسة ليزر', 'الليزر والتجميل'),
      ('${U(10)}', 'كشف جلديه', 'الجلدية'), ('${U(11)}', 'تغذيه علاجيه', 'قسم تجربة');`);
  await db.exec(M0);
  // leads: 21 booked_by sara; 22 last real CS attempt = إيمان (extra CS role), later a system line; 23 only a reception attempt → assigned_to sara; 24 nothing
  await db.exec(`insert into public.leads(id, booked_by, assigned_to, requested_department) values ('${U(21)}', '${U(2)}', null, null), ('${U(22)}', null, null, null), ('${U(23)}', null, '${U(2)}', null), ('${U(24)}', null, null, null), ('${U(25)}', null, null, 'نسا');
    insert into public.lead_attempts(lead_id, employee_id, attempt_date, notes) values ('${U(22)}', '${U(2)}', '2026-11-01', 'أول مكالمة'), ('${U(22)}', '${U(5)}', '2026-11-02', 'كلمته'),
      ('${U(22)}', '${U(2)}', '2026-11-03', 'حجز تلقائي من الاستقبال: …'), ('${U(23)}', '${U(4)}', '2026-11-02', 'الاستقبال كلمه');
    insert into public.lead_invoices(lead_id, amount, service_name, uploaded_by, uploaded_at) values
      ('${U(21)}', 100, 'كشف باطنه', '${U(3)}', '2026-11-10'), ('${U(22)}', 200, 'ليزر تجميلي', '${U(3)}', '2026-11-10'), ('${U(23)}', 300, 'كشف استشاري مخ واعصاب', '${U(3)}', '2026-11-10'),
      ('${U(24)}', 400, 'تغذيه', '${U(3)}', '2026-11-10'), ('${U(24)}', 50, null, '${U(3)}', '2026-11-10'), ('${U(25)}', 60, 'شيء', '${U(3)}', '2026-11-10');`);
  const def0 = (await db.query("select pg_get_functiondef('public.leads_dashboard_kpis(date,date)'::regprocedure) d")).rows[0].d;
  await db.exec(M);
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const one = async (sql, ...a) => (await db.query(sql, a)).rows[0].r;
  assert.equal(await one("select public.lead_text_fold('  إستشارة  جلديّة ') r"), 'استشارهجلديه');
  const dep = s => one('select public.lead_service_department($1) r', s);
  assert.equal(await dep('كشف باطنه'), 'الباطنة العامة', 'exact catalog name (folded)');
  assert.equal(await dep('ليزر تجميلي'), 'الليزر والتجميل', 'keyword → live catalog department');
  assert.equal(await dep('جلدية'), 'الجلدية', 'keyword جلد');
  assert.equal(await dep('كشف استشاري مخ واعصاب'), 'مخ وأعصاب', 'keyword with no catalog department → label');
  assert.equal(await dep('تغذيه'), 'تغذية', 'trial catalog ignored → label');
  assert.equal(await dep('شيء'), null); assert.equal(await dep(null), null); assert.equal(await dep(''), null);
  const emp = l => one('select public.lead_invoice_employee($1) r', U(l));
  assert.deepEqual([await emp(21), await emp(22), await emp(23), await emp(24)], [U(2), U(5), U(2), null], 'booked_by → last real CS attempt (extra role, system line ignored) → assigned_to');
  // trigger on new invoices
  await db.exec(`insert into public.lead_invoices(lead_id, amount, service_name, uploaded_by, department) values ('${U(24)}', 70, 'ليزر', '${U(3)}', 'أسنان');
    insert into public.lead_invoices(lead_id, amount, service_name, uploaded_by) values ('${U(25)}', 80, 'ليزر', '${U(3)}'), ('${U(22)}', 90, 'جلديه', '${U(3)}');`);
  const nw = (await db.query('select amount::int a, department, credited_to from public.lead_invoices where amount in (70, 80, 90) order by amount')).rows;
  assert.deepEqual(nw.map(r => [r.a, r.department, r.credited_to]), [[70, 'أسنان', null], [80, 'نسا', null], [90, 'الجلدية', U(5)]], 'uploader choice kept / requested_department / service name; credited_to filled');
  // backfill: only null new columns, leads untouched, ends in rollback
  const leadsBefore = JSON.stringify((await db.query('select * from public.leads order by id')).rows);
  await db.exec(BF.replace(/rollback;\s*$/, 'commit;'));
  const old = (await db.query('select amount::int a, department, credited_to from public.lead_invoices where amount not in (70, 80, 90) order by amount')).rows;
  assert.deepEqual(old.map(r => [r.a, r.department, r.credited_to]), [[50, null, null], [60, 'نسا', null], [100, 'الباطنة العامة', U(2)], [200, 'الليزر والتجميل', U(5)], [300, 'مخ وأعصاب', U(2)], [400, 'تغذية', null]]);
  assert.equal(JSON.stringify((await db.query('select * from public.leads order by id')).rows), leadsBefore, 'no lead touched («بدون تعارض»)');
  assert.equal((await db.query("select department from public.lead_invoices where amount = 70")).rows[0].department, 'أسنان', 'a set value is kept');
  assert.match(BF.trim(), /rollback;$/, 'backfill ends in ROLLBACK by default');
  // dashboard: by credited_to with «رفعها», departments from the invoice
  const k = await one("select public.leads_dashboard_kpis(null, null) r");
  const byEmp = Object.fromEntries(k.income_by_employee.map(e => [e.employee_name, [e.invoices_count, Number(e.total), e.uploaded_by_name]]));
  assert.deepEqual(byEmp, { 'سارة': [2, 400, 'مسؤول الصفحات'], 'إيمان': [2, 290, 'مسؤول الصفحات'], 'غير معروف': [5, 660, 'مسؤول الصفحات'] });
  const byDept = Object.fromEntries(k.income_by_department.map(d => [d.department, d.invoices_count]));
  assert.deepEqual(byDept, { 'الباطنة العامة': 1, 'الليزر والتجميل': 1, 'مخ وأعصاب': 1, 'تغذية': 1, 'غير محدد': 1, 'نسا': 2, 'أسنان': 1, 'الجلدية': 1 });
  // rollback: dashboard definition back byte-for-byte, columns / trigger / helpers gone; re-apply
  await db.exec(RB);
  assert.equal((await db.query("select pg_get_functiondef('public.leads_dashboard_kpis(date,date)'::regprocedure) d")).rows[0].d, def0, 'dashboard restored');
  assert.equal((await db.query("select count(*)::int n from information_schema.columns where table_name = 'lead_invoices' and column_name in ('department','credited_to')")).rows[0].n, 0);
  assert.equal(await one("select to_regprocedure('public.lead_service_department(text)') r"), null);
  await db.exec(M);
  const body = M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('commit;'));
  assert.ok(LIVE.includes(body.trim()), 'live test carries the migration body');
  assert.match(LIVE.trim(), /rollback;$/);
  console.log('PASS lead invoices department: Arabic folding, catalog / keyword / label mapping (trial ignored), employee = booked_by → last real CS attempt → assigned_to, trigger fills new invoices (uploader choice kept), backfill only null new columns and no lead touched (ROLLBACK by default), dashboard by credited_to + «رفعها» + invoice department, byte-for-byte rollback, re-apply.');
})().catch(e => { console.error(e); process.exit(1); });
