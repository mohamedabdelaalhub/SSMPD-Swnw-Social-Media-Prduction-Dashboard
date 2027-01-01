// ci:fast
// «بيان الحالات» phase 2 (20261217110000) on PGlite with stand-in tables, on top of phase 1 (20261217100000): seven more read-only reports.
// Checks: each report calls its own gate; per department / doctor (total, monthly), average case, new vs returning patients; top services by
// count and by revenue with shares; peak hours per weekday × hour with the average per hour; average case value against the previous month;
// discounts per employee with % of gross; lost follow-ups = open reminders due in the period with no visit since (file number only, closed and
// booked ones left out, test patients left out); filters; grants (helpers not callable); read-only; applying twice refused; rollback clean.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const MIG = 'supabase/migrations/20261217100000_case_statement_phase1.sql', MIG2 = 'supabase/migrations/20261217110000_case_statement_phase2.sql', RB2 = 'supabase/rollbacks/20261217110000_case_statement_phase2.rollback.sql';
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

  // phase 2 stand-ins: visits (patient + opened), follow-ups, the business day, test flags
  await db.exec(`create schema clinic_finance;
  create table clinic_reception.visits(id uuid primary key, patient_id uuid, opened_at timestamptz);
  create table clinic_reception.patients(id uuid primary key, workspace_id uuid, file_no text);
  create table clinic_reception.follow_ups(id uuid primary key default gen_random_uuid(), workspace_id uuid, patient_id uuid, provider_id uuid, due_date date, status text, attempts int default 0);
  create table public.test_flags(k text);
  create function clinic_finance.is_test(t text, k text) returns boolean language sql as $$ select exists (select 1 from public.test_flags where test_flags.k = is_test.k) $$;
  create function clinic_reception.business_day(p timestamptz default now()) returns date language sql as $$ select ((p at time zone 'Africa/Cairo') - interval '4 hours')::date $$;
  update clinic_reception.providers set active = true; alter table clinic_reception.providers add column department text;
  update clinic_reception.providers set department = case name when 'د. أحمد سامي' then 'الأسنان' else 'الجلدية' end;`);
  // visit → patient: v1 F-2431 (P1, first seen 2025), v2 F-2210 (P2 new), v3 F-0988 (P3 new), v4 P1, v5 P4, v6 P1 (2025-12-10)
  const pat = { v1: 'P1', v2: 'P2', v3: 'P3', v4: 'P1', v5: 'P4', v6: 'P1' };
  const opened = { v1: '2026-12-17 18:20+02', v2: '2026-12-16 18:40+02', v3: '2026-12-02 11:05+02', v4: '2026-11-16 18:10+02', v5: '2026-11-03 12:00+02', v6: '2025-12-10 10:00+02' };
  for (const v of Object.keys(pat)) await db.query(`insert into clinic_reception.visits values ($1,$2,$3)`, [U('7', v.slice(1)), U('6', pat[v].slice(1)), opened[v]]);
  for (const [p, file] of [['P1', 'F-2431'], ['P2', 'F-2210'], ['P3', 'F-0988'], ['P4', 'F-1112'], ['P5', 'F-5555'], ['P6', 'F-6666']])
    await db.query(`insert into clinic_reception.patients values ($1,'00000000-0000-4000-8000-0000000000a1',$2)`, [U('6', p.slice(1)), file]);
  // follow-ups due in Dec: P5 open (missed), P2 open but came after (not missed), P4 booked (not missed), P6 closed (not counted), P3 open test patient (left out)
  const fu = [['P5', 'd1', '2026-12-09', 'open', 2], ['P2', 'd2', '2026-12-10', 'open', 0], ['P4', 'd1', '2026-12-11', 'booked', 1], ['P6', 'd2', '2026-12-12', 'closed', 0], ['P3', 'd2', '2026-12-05', 'open', 0]];
  for (const [p, d, due, st, at] of fu) await db.query(`insert into clinic_reception.follow_ups(workspace_id, patient_id, provider_id, due_date, status, attempts) values ('00000000-0000-4000-8000-0000000000a1',$1,$2,$3,$4,$5)`, [U('6', p.slice(1)), U('d', d.slice(1)), due, st, at]);
  await db.query(`insert into public.test_flags values ($1)`, [U('6', 3)]);
  await db.exec(fs.readFileSync(MIG, 'utf8'));
  await db.exec(fs.readFileSync(MIG2, 'utf8'));
  const q = async (sql, p) => (await db.query(sql, p)).rows[0].r;
  const gate = async (fn, code, args = "'2026-12-01','2026-12-17',null,'{}'") => { await db.exec('delete from public.gate_log'); const r = await q(`select public.${fn}(${args}) r`);
    assert.deepEqual((await db.query('select code from public.gate_log')).rows.map(x => x.code), [code], fn + ' gate'); return r; };

  const reg = (await db.query(`select code from public.report_registry where sort >= 405 and code not in ('cases_by_employee','cases_compare') order by sort`)).rows.map(r => r.code);
  assert.deepEqual(reg, ['cases_by_department', 'cases_by_doctor', 'top_services', 'peak_hours', 'avg_case_value', 'discounts_by_employee', 'lost_followups']);
  assert.equal((await db.query(`select count(*)::int n from public.report_access where report_code = any($1)`, [reg])).rows[0].n, 21);

  // 3) per department — total: average case, new vs returning (P1 seen in 2025 → returning; P2, P3 new)
  let d = await gate('report_cases_by_department', 'cases_by_department');
  const dep = Object.fromEntries(d.rows.map(r => [r.name, r]));
  assert.deepEqual([dep['الأسنان'].visits, dep['الأسنان'].net, dep['الأسنان'].avg_case, dep['الأسنان'].new_patients, dep['الأسنان'].returning_patients], [1, 700, 700, 0, 1]);
  assert.deepEqual([dep['الجلدية'].visits, dep['الجلدية'].net, dep['الجلدية'].avg_case, dep['الجلدية'].new_patients], [2, 760, 380, 2]);
  assert.deepEqual([d.totals.visits, d.totals.net, d.totals.new_patients, d.totals.returning_patients], [3, 1460, 2, 1]);
  d = await gate('report_cases_by_department', 'cases_by_department', `'2026-11-01','2026-12-17',null,'{"group":"month"}'`);
  assert.deepEqual([...new Set(d.rows.map(r => r.period))], ['2026-11', '2026-12']);
  // 4) per doctor
  d = await gate('report_cases_by_doctor', 'cases_by_doctor');
  assert.deepEqual(d.rows.map(r => [r.name, r.specialty, r.visits]), [['د. هبة أحمد', 'الجلدية', 2], ['د. أحمد سامي', 'الأسنان', 1]]);

  // 8) top services — by count, then by revenue
  let t = await gate('report_top_services', 'top_services');
  assert.deepEqual(t.rows.map(r => [r.rank, r.service, r.services]), [[1, 'كشف جلدية', 2], [2, 'تنظيف جير', 1], [3, 'كشف أسنان', 1]]);
  assert.equal(t.rows[0].share, 52.1); assert.equal(t.totals.distinct_services, 3);
  t = await gate('report_top_services', 'top_services', `'2026-12-01','2026-12-17',null,'{"order":"revenue"}'`);
  assert.deepEqual(t.rows.map(r => r.service), ['كشف جلدية', 'تنظيف جير', 'كشف أسنان']);

  // 9) peak hours — Cairo time, weekday 0 = Sunday; Dec 1–17 has 3 Wednesdays and 3 Thursdays
  const p = await gate('report_peak_hours', 'peak_hours');
  const cell = (dw, h) => p.cells.find(c => c.dow === dw && c.hour === h);
  assert.equal(cell(4, 18).cases, 1); assert.equal(cell(3, 18).cases, 1); assert.equal(cell(3, 11).cases, 1);   // 17 Thu 18:20, 16 Wed 18:40, 2 Wed 11:05
  assert.equal(cell(3, 18).avg, 0.3); assert.equal(cell(4, 18).avg, 0.3);
  assert.deepEqual([p.peak.dow, p.peak.hour], [3, 11]); // a tie → the earliest weekday / hour assert.deepEqual(p.totals, { cases: 3, days: 17 });

  // 10) average case value against the same days of the previous month
  let a = await gate('report_avg_case_value', 'avg_case_value');
  assert.deepEqual(a.previous, { from: '2026-11-01', to: '2026-11-17' });
  assert.deepEqual([a.totals.cases, a.totals.avg, a.totals.prev_cases, a.totals.prev_avg, a.totals.pct], [3, 486.67, 2, 285, 70.8]);
  const av = Object.fromEntries(a.rows.map(r => [r.name, r]));
  assert.deepEqual([av['الأسنان'].avg, av['الأسنان'].prev_avg, av['الأسنان'].pct, av['الجلدية'].prev_avg], [700, 285, 145.6, null]);
  a = await gate('report_avg_case_value', 'avg_case_value', `'2026-12-01','2026-12-17',null,'{"dim":"doctor"}'`);
  assert.deepEqual(a.rows.map(r => r.name), ['د. أحمد سامي', 'د. هبة أحمد']);

  // 11) discounts per employee
  const ds = await gate('report_discounts_by_employee', 'discounts_by_employee', `'2026-11-01','2026-12-17',null,'{}'`);
  const de = Object.fromEntries(ds.rows.map(r => [r.employee, r]));
  assert.deepEqual([de['مروة'].cases_discounted, de['مروة'].discount, de['مروة'].gross, de['مروة'].pct], [1, 100, 1100, 9.1]);
  assert.deepEqual([de['كريم'].cases_discounted, de['كريم'].discount, de['كريم'].pct], [2, 70, 6.4]);
  assert.deepEqual([ds.totals.discount, ds.totals.pct, ds.threshold], [170, 7.7, 8]);

  // 13) lost follow-ups: only P5 (open, due 9 Dec, no visit since); file number only
  const lf = await gate('report_lost_followups', 'lost_followups', `'2026-12-01','2026-12-17',null,'{}'`);
  assert.deepEqual(lf.rows.map(r => [r.patient_file, r.due_date, r.attempts, r.doctor]), [['F-5555', '2026-12-09', 2, 'د. أحمد سامي']]);
  assert.deepEqual([lf.totals.missed, lf.totals.due, lf.totals.pct], [1, 3, 33.3]);
  assert(!JSON.stringify(lf.rows).match(/name"|phone/), 'file number only');
  const lf2 = await q(`select public.report_lost_followups('2026-12-01','2026-12-17',null,'{"specialty":"الجلدية"}') r`);
  assert.deepEqual([lf2.totals.missed, lf2.totals.due], [0, 1]);

  // filters reach the line reports
  t = await q(`select public.report_top_services('2026-12-01','2026-12-17',null,$1) r`, [{ employee_id: U('e', 2) }]);
  assert.deepEqual(t.rows.map(r => r.service), ['كشف جلدية']);
  // the gates refuse
  await db.exec(`insert into public.deny values ('peak_hours')`);
  await assert.rejects(db.query(`select public.report_peak_hours('2026-12-01','2026-12-17',null,'{}')`), /صلاحية/);
  await db.exec('delete from public.deny');
  await assert.rejects(db.query(`select public.report_top_services('2019-01-01','2026-12-17',null,'{}')`), /راجع الفترة/);

  // grants
  const g = (await db.query(`select p.proname, has_function_privilege('authenticated', p.oid, 'execute') x from pg_proc p
    where p.proname in ('report_case_lines_f','report_case_breakdown','report_cases_by_department','report_cases_by_doctor','report_top_services','report_peak_hours','report_avg_case_value','report_discounts_by_employee','report_lost_followups') order by 1`)).rows;
  assert.deepEqual(g.filter(r => !r.x).map(r => r.proname), ['report_case_breakdown', 'report_case_lines_f']);
  assert.equal(g.length, 9);
  // read-only
  const cnt = async () => (await db.query(`select (select count(*) from clinic_reception.follow_ups) + (select count(*) from clinic_reception.visits) n`)).rows[0].n;
  const before = await cnt(); await q(`select public.report_lost_followups('2020-01-01','2026-12-17',null,'{}') r`); assert.equal(await cnt(), before);
  await assert.rejects(db.exec(fs.readFileSync(MIG2, 'utf8')), /تم تطبيق هذا الملف من قبل/);
  await db.exec('rollback').catch(() => {});
  // rollback removes phase 2 only
  await db.exec(fs.readFileSync(RB2, 'utf8'));
  assert.equal((await db.query(`select to_regprocedure('public.report_top_services(date,date,uuid,jsonb)') t`)).rows[0].t, null);
  assert.equal((await db.query(`select to_regprocedure('public.report_case_lines_f(date,date,uuid,jsonb)') t`)).rows[0].t, null);
  assert.notEqual((await db.query(`select to_regprocedure('public.report_case_statement(date,date,uuid,jsonb)') t`)).rows[0].t, null, 'phase 1 kept');
  assert.equal((await db.query(`select count(*)::int n from public.report_registry`)).rows[0].n, 3);
  console.log('PASS case statement phase 2 SQL: 7 reports gated — department/doctor with average case + new vs returning, top services, peak hours, average case vs last month, discounts per employee, lost follow-ups (file number only); filters; grants; read-only; rollback keeps phase 1.');
})().catch(e => { console.error(e); process.exit(1); });
