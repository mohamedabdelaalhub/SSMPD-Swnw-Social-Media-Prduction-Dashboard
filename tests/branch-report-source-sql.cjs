// ci:fast
// 20261210110000 «مصدر واحد للفرع في التقارير» (PGlite) on the LIVE bodies of public.report_gl and clinic_finance.dept_net_month (read
// 2026-12-09 through the mailbox), over stand-ins of what they read:
//   - report_gl: a non-reception entry (expense, doctor payment …) now belongs to its entries.branch_id (was «unallocated» in a branch
//     report); a reception entry still belongs to its branch; consolidated (null) unchanged; Zamzam lines only in Zamzam;
//   - dept_net_month(month) byte-identical to before (every existing caller); dept_net_month(month, branch) = that branch only —
//     reception collections, nursing orders, lead-sourced collections, overhead — and the fixed-overhead bridge only for the default branch;
//   - anchors once each, second run refused, exact rollback (incl. dropping the 2-argument function), live body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210110000_branch_report_source.sql'), RB = R('supabase/rollbacks/20261210110000_branch_report_source.rollback.sql');
const LIVE = R('tests/branch-report-source-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', WS = U(10), WZ = U(12);
const M0 = new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }).slice(0, 8) + '01';
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance;
    create table public.branch_settings(branch_id uuid primary key, is_default boolean); insert into public.branch_settings values ('${SONO}', true), ('${ZM}', false);
    create function public.default_branch_id() returns uuid language sql stable as $$ select branch_id from public.branch_settings where is_default $$;
    create table clinic_reception.workspaces(id uuid primary key, mode text, branch_id uuid); insert into clinic_reception.workspaces values ('${WS}','live','${SONO}'),('${WZ}','live','${ZM}'),('${U(13)}','trial',null);
    create table clinic_finance.accounts(code text primary key, name text, kind text);
    insert into clinic_finance.accounts values ('4111','إيراد','income'),('5111','أتعاب','expense'),('5201','إيجار','expense'),('1111','نقدية','asset'),('5233','منصات','expense');
    create table clinic_finance.account_config(code text, parent_code text);
    create table clinic_finance.entries(id uuid primary key, source text, source_id uuid, business_date date, branch_id uuid);
    create table clinic_finance.lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
    create table clinic_reception.journal(id uuid primary key, workspace_id uuid, finance_entry_id uuid);
    create table clinic_finance.periods(closed_through date);
    create table clinic_finance.monthly_fixed_overhead(month_key text, amount numeric); insert into clinic_finance.monthly_fixed_overhead values ('default', 3000);
    create table public.leads(id uuid primary key);
    create table clinic_reception.payments(id uuid primary key, workspace_id uuid, amount numeric, created_at timestamptz, created_by uuid);
    create table clinic_reception.allocations(payment_id uuid, invoice_id uuid, amount numeric);
    create table clinic_reception.invoices(id uuid primary key, amount numeric, order_id uuid);
    create table clinic_reception.orders(id uuid primary key, workspace_id uuid, net_revenue numeric, status text, completed_at timestamptz, performed_by uuid, executed_by uuid);
    create table clinic_reception.appointments(id uuid primary key, workspace_id uuid);
    create table lrr(appointment_id uuid, lead_id uuid, collected numeric);
    create function clinic_reception.business_day(t timestamptz) returns date language sql stable as $$ select (t at time zone 'Africa/Cairo')::date $$;
    create function public.staff_bd_lo(d date) returns timestamptz language sql stable as $$ select (d::text || ' 00:00+02')::timestamptz $$;
    create function clinic_finance.order_direct_costs(o uuid) returns table(fees numeric, cuts numeric, supplies numeric) language sql stable as $$ select 50::numeric, 0::numeric, 10::numeric where o is not null $$;
    create function public.staff_target_dept(a uuid) returns text language sql stable as $$ select case when a = '${U(1)}' then 'reception' when a = '${U(2)}' then 'nursing' else 'other' end $$;
    create function clinic_reception.lead_revenue_rows(f date, t date) returns setof lrr language sql stable as $$ select * from lrr $$;
    create function clinic_reception.lead_sourced(a uuid) returns boolean language sql stable as $$ select true $$;
    create function clinic_reception.lead_cs_responsible(a uuid, l uuid) returns uuid language sql stable as $$ select '${U(3)}'::uuid $$;`);
  await db.exec(R('tests/fixtures/branch-report-report-gl-live.sql').replace(/\s*$/, ';'));
  await db.exec(R('tests/fixtures/branch-report-dept-net-month-live.sql').replace(/\s*$/, ';'));
  await db.exec(`revoke all on function clinic_finance.dept_net_month(date) from public;`);
  // data: Sono reception revenue (journal), Sono rent (no journal), Zamzam reception revenue + Zamzam rent
  const E = async (id, src, br, ws, lines) => { await db.query('insert into clinic_finance.entries values ($1,$2,$1,$3,$4)', [id, src, M0, br]);
    if (ws) await db.query('insert into clinic_reception.journal values ($1,$2,$1)', [id, ws]);
    for (const [a, d, c] of lines) await db.query('insert into clinic_finance.lines values ($1,$2,$3,$4)', [id, a, d, c]); };
  await E(U(51), 'reception_service', SONO, WS, [['1111', 1000, 0], ['4111', 0, 1000]]);
  await E(U(52), 'general_expense', SONO, null, [['5201', 400, 0], ['1111', 0, 400]]);
  await E(U(53), 'reception_service', ZM, WZ, [['1111', 700, 0], ['4111', 0, 700]]);
  await E(U(54), 'general_expense', ZM, null, [['5201', 250, 0], ['1111', 0, 250]]);
  for (const [p, ws, amt, by] of [[U(61), WS, 900, U(1)], [U(62), WZ, 600, U(1)]]) { await db.query("insert into clinic_reception.payments values ($1,$2,$3,now(),$4)", [p, ws, amt, by]);
    const inv = U(+p.slice(-2) + 10); await db.query('insert into clinic_reception.invoices values ($1,$2,$1)', [inv, amt]); await db.query('insert into clinic_reception.allocations values ($1,$2,$3)', [p, inv, amt]); }
  await db.query("insert into clinic_reception.orders values ($1,$2,200,'completed',now(),$3,null),($4,$5,150,'completed',now(),$3,null)", [U(81), WS, U(2), U(82), WZ]);
  await db.query('insert into clinic_reception.appointments values ($1,$2),($3,$4)', [U(91), WS, U(92), WZ]);
  await db.query('insert into lrr values ($1,null,120),($2,null,80)', [U(91), U(92)]);
  const gl = async b => (await db.query(`select account, sum(debit) d, sum(credit) c from public.report_gl($1) where in_branch group by 1 order by 1`, [b])).rows.map(r => [r.account, +r.d, +r.c]);
  const dnm = async b => (await db.query(b === undefined ? 'select * from clinic_finance.dept_net_month(current_date)' : 'select * from clinic_finance.dept_net_month(current_date, $1)', b === undefined ? [] : [b])).rows
    .map(r => [r.dept, +r.revenue, +r.performer_fees, +r.supplies, +r.overhead_share, +r.net, +r.overhead_total]);
  const glAll0 = await gl(null), glSono0 = await gl(SONO), dnm0 = await dnm();
  assert.deepEqual(glSono0, [['1111', 1000, 0], ['4111', 0, 1000]], 'before: Sono branch report misses the Sono rent (unallocated)');
  await db.exec(MIG); await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  assert.deepEqual(await gl(null), glAll0, 'consolidated unchanged');
  assert.deepEqual(await gl(SONO), [['1111', 1000, 400], ['4111', 0, 1000], ['5201', 400, 0]], 'Sono now includes its own rent');
  assert.deepEqual(await gl(ZM), [['1111', 700, 250], ['4111', 0, 700], ['5201', 250, 0]], 'Zamzam only its own lines');
  assert.deepEqual(await dnm(), dnm0, 'dept_net_month(month) byte-identical');
  const s = await dnm(SONO), z = await dnm(ZM), f = (rows, d) => rows.find(r => r[0] === d);
  assert.equal(f(s, 'reception')[1], 900); assert.equal(f(z, 'reception')[1], 600); assert.equal(f(dnm0, 'reception')[1], 1500);
  assert.equal(f(s, 'nursing')[1], 200); assert.equal(f(z, 'nursing')[1], 150);
  assert.equal(f(s, 'customer_service')[1], 120); assert.equal(f(z, 'customer_service')[1], 80);
  assert.equal(f(z, 'center')[6], 250, 'Zamzam overhead = its own expense lines, no Sono fixed-overhead bridge');
  assert.ok(f(s, 'center')[6] >= 400, 'Sono overhead = its own lines (bridge may raise it to the fixed amount)');
  // rollback
  await db.exec(RB);
  assert.deepEqual(await gl(SONO), glSono0); assert.deepEqual(await dnm(), dnm0);
  assert.equal((await db.query("select to_regprocedure('clinic_finance.dept_net_month(date,uuid)') p")).rows[0].p, null);
  console.log('PASS branch report source: report_gl uses entries.branch_id (Sono rent now in Sono, Zamzam only Zamzam, consolidated unchanged), dept_net_month(month) identical + per-branch (reception / nursing / leads / overhead, bridge only Sono), exact rollback, live body verbatim.');
})().catch(e => { console.error(e); process.exit(1); });
