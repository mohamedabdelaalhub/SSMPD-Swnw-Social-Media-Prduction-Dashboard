// ci:fast
// «بيان الحالات» phase 1 (20261217100000): the three new read-only reports + the filter lists, on PGlite with stand-in tables.
// Checks: each report calls its own gate; the detail shows file numbers only, the employee, who pays and how; totals cover every line
// even past the 3000-line list; filters by department / doctor / employee; daily / monthly grouping per employee; the month and year
// comparison against the same days; «منذ البداية» (2020-01-01) accepted, earlier refused; bad filter ids ignored; rollback removes all.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const MIG = 'supabase/migrations/20261217100000_case_statement_phase1.sql', RB = 'supabase/rollbacks/20261217100000_case_statement_phase1.rollback.sql';
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create schema clinic_reception;
  create table public.admins(id uuid primary key, name text);
  insert into public.admins values ('00000000-0000-4000-8000-0000000000e1','مروة'),('00000000-0000-4000-8000-0000000000e2','كريم');
  create table public.report_registry(code text primary key, title text, area text, sort int, sensitive boolean);
  create table public.report_access(id uuid primary key default gen_random_uuid(), report_code text, role text, admin_id uuid);
  create table public.gate_log(code text); create table public.deny(code text);
  create function public.report_allowed(c text) returns boolean language sql as $$ select not exists (select 1 from public.deny d where d.code = c) $$;
  create function public.report_require(c text) returns void language plpgsql as $$ begin insert into public.gate_log values (c);
    if not public.report_allowed(c) then raise exception 'ليس لديك صلاحية لهذا التقرير'; end if; end $$;
  create table clinic_reception.workspaces(id uuid primary key, mode text, branch_id uuid);
  insert into clinic_reception.workspaces values ('00000000-0000-4000-8000-0000000000a1','live','00000000-0000-4000-8000-0000000000b1');
  create function public.report_workspaces(b uuid) returns table(workspace_id uuid, branch_id uuid, branch_name text) language sql as
    $$ select id, branch_id, 'حدائق الأهرام'::text from clinic_reception.workspaces where mode = 'live' and (b is null or branch_id = b) $$;
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(), workspace_id uuid, department text);
  insert into clinic_reception.services(workspace_id, department) values ('00000000-0000-4000-8000-0000000000a1','الأسنان'),('00000000-0000-4000-8000-0000000000a1','الجلدية');
  create table clinic_reception.providers(id uuid primary key, workspace_id uuid, name text, active boolean default true);
  insert into clinic_reception.providers values ('00000000-0000-4000-8000-0000000000d1','00000000-0000-4000-8000-0000000000a1','د. أحمد سامي'),
    ('00000000-0000-4000-8000-0000000000d2','00000000-0000-4000-8000-0000000000a1','د. هبة أحمد');
  create table clinic_reception.orders(id uuid primary key, workspace_id uuid, created_by uuid, created_at timestamptz, completed_at timestamptz);
  create table clinic_reception.invoices(id uuid primary key, order_id uuid unique);
  create table clinic_reception.entities(id uuid primary key, kind text);
  insert into clinic_reception.entities values ('00000000-0000-4000-8000-0000000000c1','insurer'),('00000000-0000-4000-8000-0000000000c2','discount');
  create table clinic_reception.claims(id uuid primary key default gen_random_uuid(), invoice_id uuid unique, entity_id uuid);
  create table clinic_reception.payments(id uuid primary key, method text);
  create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(), invoice_id uuid, payment_id uuid);
  -- stand-in for public.report_orders (the real one applies the work day and the test-patient exclusion)
  create table public.t_lines(order_id uuid, day date, visit_id uuid, patient_file text, service_name text, specialty text, provider_id uuid,
    provider_name text, gross numeric, discount numeric, net numeric, payer numeric, package_covered boolean default false);
  create function public.report_orders(a date, b date, br uuid) returns table(order_id uuid, workspace_id uuid, branch_name text, day date, visit_id uuid,
    patient_file text, service_name text, specialty text, provider_id uuid, provider_name text, doctor_key text, gross numeric, discount numeric,
    net numeric, payer numeric, invoiced boolean, package_covered boolean) language sql as
    $$ select t.order_id, '00000000-0000-4000-8000-0000000000a1'::uuid, 'حدائق الأهرام', t.day, t.visit_id, t.patient_file, t.service_name, t.specialty,
         t.provider_id, t.provider_name, null::text, t.gross, t.discount, t.net, t.payer, true, t.package_covered from public.t_lines t where t.day between a and b $$;
  `);
  // fixture: 4 lines this period (Dec), 2 lines the previous month (Nov), 1 last year
  const L = [
    // id, day, visit, file, service, spec, doctor, emp, gross, disc, payer, pay methods, entity
    ['01', '2026-12-17', 'v1', 'F-2431', 'كشف أسنان', 'الأسنان', 'd1', 'e1', 300, 0, 0, ['cash'], null],
    ['02', '2026-12-17', 'v1', 'F-2431', 'تنظيف جير', 'الأسنان', 'd1', 'e1', 500, 100, 0, ['pos', 'instapay'], null],
    ['03', '2026-12-16', 'v2', 'F-2210', 'كشف جلدية', 'الجلدية', 'd2', 'e2', 400, 0, 400, [], 'c1'],
    ['04', '2026-12-02', 'v3', 'F-0988', 'كشف جلدية', 'الجلدية', 'd2', 'e2', 400, 40, 200, ['cash'], 'c2'],
    ['05', '2026-11-16', 'v4', 'F-1111', 'كشف أسنان', 'الأسنان', 'd1', 'e1', 300, 0, 0, ['cash'], null],
    ['06', '2026-11-03', 'v5', 'F-1112', 'كشف أسنان', 'الأسنان', 'd1', 'e2', 300, 30, 0, ['cash'], null],
    ['07', '2025-12-10', 'v6', 'F-1113', 'كشف جلدية', 'الجلدية', 'd2', 'e2', 350, 0, 0, ['cash'], null]];
  const U = (p, n) => '00000000-0000-4000-8000-' + (p + String(n)).padStart(12, '0');
  for (const [id, day, v, file, svc, spec, d, e, g, dc, payer, methods, ent] of L) {
    const oid = U('f', id), iid = U('9', id), vid = U('7', v.slice(1));
    await db.query(`insert into public.t_lines values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)`,
      [oid, day, vid, file, svc, spec, U('d', d.slice(1)), d === 'd1' ? 'د. أحمد سامي' : 'د. هبة أحمد', g, dc, g - dc, payer]);
    await db.query(`insert into clinic_reception.orders values ($1,'00000000-0000-4000-8000-0000000000a1',$2,$3::date + time '12:00',$3::date + ('13:' || lpad($4,2,'0'))::time)`,
      [oid, U('e', e.slice(1)), day, id]);
    await db.query(`insert into clinic_reception.invoices values ($1,$2)`, [iid, oid]);
    if (ent) await db.query(`insert into clinic_reception.claims(invoice_id, entity_id) values ($1,$2)`, [iid, ent === 'c1' ? U('c', 1) : U('c', 2)]);
    for (const [k, m] of methods.entries()) { const pid = U('8', id + k); await db.query(`insert into clinic_reception.payments values ($1,$2)`, [pid, m]); await db.query(`insert into clinic_reception.allocations(invoice_id, payment_id) values ($1,$2)`, [iid, pid]); }
  }
  await db.exec(fs.readFileSync(MIG, 'utf8'));
  const q = async (sql, p) => (await db.query(sql, p)).rows[0].r;
  const gates = async () => (await db.query('select code from public.gate_log')).rows.map(r => r.code);

  // registry + access rows
  const reg = (await db.query(`select code, area, sensitive from public.report_registry order by sort`)).rows;
  assert.deepEqual(reg.map(r => r.code), ['case_statement', 'cases_by_employee', 'cases_compare']);
  assert(reg.every(r => r.area === 'cases' && r.sensitive === false));
  const acc = (await db.query(`select report_code, role from public.report_access order by 1, 2`)).rows.map(r => r.report_code + ':' + r.role);
  assert.equal(acc.length, 9); assert(acc.includes('case_statement:accountant') && acc.includes('cases_compare:general_manager'));

  // 1) the detail
  let d = await q(`select public.report_case_statement('2026-12-01','2026-12-17',null,'{}') r`);
  assert.deepEqual(await gates(), ['case_statement']);
  assert.equal(d.rows.length, 4); assert.equal(d.shown, 4);
  assert.deepEqual(d.totals, { cases: 3, services: 4, gross: 1600, discount: 140, net: 1460 });
  const r0 = d.rows[0];
  assert.equal(r0.patient_file, 'F-2431'); assert.equal(r0.service, 'تنظيف جير'); assert.equal(r0.employee, 'مروة'); assert.equal(r0.pay_method, 'instapay,pos');
  assert(!('patient_name' in r0) && !('phone' in r0) && !JSON.stringify(d).includes('phone'), 'file number only');
  const kinds = Object.fromEntries(d.rows.map(r => [r.patient_file + r.service, r.payer_kind]));
  assert.equal(kinds['F-2210كشف جلدية'], 'insurance'); assert.equal(kinds['F-0988كشف جلدية'], 'contract'); assert.equal(kinds['F-2431كشف أسنان'], 'cash');
  assert.deepEqual(d.options.employees.map(e => e.name), ['كريم', 'مروة']); assert.deepEqual(d.options.specialties, ['الأسنان', 'الجلدية']);
  // filters: department / doctor / employee, bad ids ignored
  d = await q(`select public.report_case_statement('2026-12-01','2026-12-17',null,'{"specialty":"الجلدية"}') r`); assert.equal(d.rows.length, 2);
  d = await q(`select public.report_case_statement('2026-12-01','2026-12-17',null,$1) r`, [{ provider_id: U('d', 1) }]); assert.equal(d.rows.length, 2);
  d = await q(`select public.report_case_statement('2026-12-01','2026-12-17',null,$1) r`, [{ employee_id: U('e', 2) }]); assert.equal(d.totals.net, 760);
  d = await q(`select public.report_case_statement('2026-12-01','2026-12-17',null,'{"provider_id":"x; drop table","employee_id":"1"}') r`); assert.equal(d.rows.length, 4);
  // «منذ البداية» allowed, before 2020 / reversed refused
  d = await q(`select public.report_case_statement('2020-01-01','2026-12-17',null,'{}') r`); assert.equal(d.totals.services, 7);
  await assert.rejects(db.query(`select public.report_case_statement('2019-12-31','2026-12-17',null,'{}')`), /راجع الفترة/);
  await assert.rejects(db.query(`select public.report_case_statement('2026-12-17','2026-12-01',null,'{}')`), /راجع الفترة/);
  // the gate refuses
  await db.exec(`insert into public.deny values ('case_statement')`);
  await assert.rejects(db.query(`select public.report_case_statement('2026-12-01','2026-12-17',null,'{}')`), /صلاحية/);
  await db.exec(`delete from public.deny`);

  // 2) per employee — total, monthly, daily
  await db.exec('delete from public.gate_log');
  let e = await q(`select public.report_cases_by_employee('2026-11-01','2026-12-17',null,'{}') r`);
  assert.deepEqual(await gates(), ['cases_by_employee']);
  assert.equal(e.group, 'total');
  const byName = Object.fromEntries(e.rows.map(r => [r.employee, r]));
  assert.deepEqual([byName['مروة'].cases, byName['مروة'].gross, byName['مروة'].discount, byName['مروة'].net], [2, 1100, 100, 1000]);
  assert.deepEqual([byName['كريم'].cases, byName['كريم'].net, byName['كريم'].discount_pct], [3, 1030, 6.4]);
  assert.equal(e.totals.net, 2030); assert.equal(e.totals.cases, 5);
  e = await q(`select public.report_cases_by_employee('2026-11-01','2026-12-17',null,'{"group":"month"}') r`);
  assert.deepEqual([...new Set(e.rows.map(r => r.period))], ['2026-11', '2026-12']);
  e = await q(`select public.report_cases_by_employee('2026-12-01','2026-12-17',null,'{"group":"day"}') r`);
  assert.deepEqual([...new Set(e.rows.map(r => r.period))], ['2026-12-02', '2026-12-16', '2026-12-17']);

  // 7) comparison — month and year, by department or doctor
  await db.exec('delete from public.gate_log');
  let c = await q(`select public.report_cases_compare('2026-12-01','2026-12-17',null,'{}') r`);
  assert.deepEqual(await gates(), ['cases_compare']);
  assert.deepEqual(c.previous, { from: '2026-11-01', to: '2026-11-17' });
  const cm = Object.fromEntries(c.rows.map(r => [r.name, r]));
  assert.deepEqual([cm['الأسنان'].cases_cur, cm['الأسنان'].cases_prev, cm['الأسنان'].net_cur, cm['الأسنان'].net_prev, cm['الأسنان'].net_pct], [1, 2, 700, 570, 22.8]);
  assert.deepEqual([cm['الجلدية'].cases_prev, cm['الجلدية'].net_pct], [0, null]);
  assert.deepEqual([c.totals.cases_cur, c.totals.cases_prev, c.totals.net_cur, c.totals.net_prev, c.totals.net_pct], [3, 2, 1460, 570, 156.1]);
  c = await q(`select public.report_cases_compare('2026-12-01','2026-12-17',null,'{"mode":"year","dim":"doctor"}') r`);
  assert.deepEqual(c.previous, { from: '2025-12-01', to: '2025-12-17' });
  assert.deepEqual(c.rows.map(r => [r.name, r.cases_prev]), [['د. هبة أحمد', 1], ['د. أحمد سامي', 0]]);

  // filters list: allowed when any of the reports is allowed, refused when none is
  const f = await q(`select public.report_case_filters(null) r`);
  assert.deepEqual(Object.keys(f).sort(), ['doctors', 'employees', 'specialties']);
  await db.exec(`insert into public.deny values ('case_statement'),('cases_by_employee'),('cases_compare'),('revenue_by_doctor')`);
  await assert.rejects(db.query(`select public.report_case_filters(null)`), /صلاحية/);
  await db.exec(`delete from public.deny`);

  // grants: helpers not callable by the app role, the four entry points are
  const g = (await db.query(`select p.proname, has_function_privilege('authenticated', p.oid, 'execute') x from pg_proc p
    where p.proname in ('report_case_lines','report_case_options','report_check_period_long','report_filter_uuid','report_case_filters','report_case_statement','report_cases_by_employee','report_cases_compare') order by 1`)).rows;
  assert.deepEqual(g.filter(r => r.x).map(r => r.proname), ['report_case_filters', 'report_case_statement', 'report_cases_by_employee', 'report_cases_compare']);
  // read-only: nothing written by the reports
  const before = (await db.query(`select (select count(*) from clinic_reception.orders) + (select count(*) from clinic_reception.payments) n`)).rows[0].n;
  await q(`select public.report_cases_compare('2020-01-01','2026-12-17',null,'{}') r`);
  assert.equal((await db.query(`select (select count(*) from clinic_reception.orders) + (select count(*) from clinic_reception.payments) n`)).rows[0].n, before);
  // applying twice is refused
  await assert.rejects(db.exec(fs.readFileSync(MIG, 'utf8')), /تم تطبيق هذا الملف من قبل/);
  await db.exec('rollback').catch(() => {});

  // rollback removes everything
  await db.exec(fs.readFileSync(RB, 'utf8'));
  assert.equal((await db.query(`select to_regprocedure('public.report_case_statement(date,date,uuid,jsonb)') t`)).rows[0].t, null);
  assert.equal((await db.query(`select to_regprocedure('public.report_case_lines(date,date,uuid)') t`)).rows[0].t, null);
  assert.equal((await db.query(`select count(*)::int n from public.report_registry`)).rows[0].n, 0);
  assert.equal((await db.query(`select count(*)::int n from public.report_access`)).rows[0].n, 0);
  console.log('PASS case statement phase 1 SQL: 3 reports gated, file numbers only, dept/doctor/employee filters, daily/monthly per employee, month/year compare, «منذ البداية», rollback clean.');
})().catch(e => { console.error(e); process.exit(1); });
