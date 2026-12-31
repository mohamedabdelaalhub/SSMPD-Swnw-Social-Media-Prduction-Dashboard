// ci:fast
// «مصروف شهري متكرر» (20261209500000, owner 2026-12-09 «اعمل المصروف الشهري المتكرر») on PGlite with the real finance chain up to
// general_expense (clinic_register_directions_payments). pg_cron is stubbed (schema cron + job table) — the migration's cron.schedule
// call is the real one. Checks: who manages / reads / is refused; the run makes ONE pending general_expense per template per month, only
// once its day has come, catches up later in the month, never twice; paused / not-yet-started templates wait; a failure (inactive owner)
// is retried the next day with the reason on the template; the requester is the owner and can't approve it — another reviewer posts it;
// cash refused; delete keeps the request; the rollback unschedules the job and keeps the created requests.
const boot = require('./helpers/clinic-finance.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const MIG = 'supabase/migrations/20261209500000_recurring_expenses.sql', RB = 'supabase/rollbacks/20261209500000_recurring_expenses.rollback.sql';
const CRON = `create schema if not exists cron; create table cron.job(jobid bigserial primary key, jobname text unique, schedule text, command text, active boolean default true);
  create function cron.schedule(n text, s text, c text) returns bigint language sql as $$ insert into cron.job(jobname, schedule, command) values (n, s, c)
    on conflict (jobname) do update set schedule = excluded.schedule, command = excluded.command returning jobid $$;
  create function cron.unschedule(j bigint) returns boolean language sql as $$ delete from cron.job where jobid = j returning true $$;`;
(async () => {
  const x = await boot(['clinic_doctor_settlements', 'clinic_supplier_finance', 'clinic_bank_insurance', 'clinic_payroll_assets_tax', 'clinic_opening_reports', 'clinic_booking_advances', 'clinic_legacy_assets', 'clinic_register_directions_payments']);
  const { db, as, id, owner } = x, mig = fs.readFileSync(MIG, 'utf8');
  await owner('select 1'); await assert.rejects(() => db.exec(mig), /pg_cron/, 'refuses without pg_cron'); await db.exec('rollback').catch(() => {});
  await owner('select 1'); await db.exec(CRON); await db.exec(mig);
  await owner('select 1'); await assert.rejects(() => db.exec(mig), /من قبل/); await db.exec('rollback').catch(() => {});
  const job = await owner("select schedule, command from cron.job where jobname = 'ssmpd-recurring-expenses-daily'");
  assert.deepEqual(job, [{ schedule: '17 5 * * *', command: 'select clinic_finance.recurring_expenses_run()' }], 'daily job at 05:17 UTC');
  const rx = async (n, a, p) => { await as(n); return (await db.query('select public.clinic_finance_recurring_expense($1,$2) v', [a, p || {}])).rows[0].v; };
  const run = async d => (await owner('select clinic_finance.recurring_expenses_run($1::date) v', [d]))[0].v;
  const FM = 3, SA = 1, ACC = 2, REC = 4;
  // roles
  const rent = await rx(FM, 'save', { name: 'إيجار المركز', category: 'rent', amount: 25000, day_of_month: 5, method: 'bank', reference: 'RENT', note: 'إيجار شهري' });
  assert(rent.id && rent.active, 'FM creates');
  const net = await rx(SA, 'save', { name: 'النت', category: 'other', amount: 850.5, day_of_month: 1, method: 'instapay', reference: 'NET-01' });
  await rx(FM, 'save', { id: net.id, name: 'النت والتليفونات', category: 'other', amount: 900, day_of_month: 1, method: 'instapay', reference: 'NET-01' });
  const list = await rx(ACC, 'list'); assert.equal(list.can_manage, false, 'accountant reads only'); assert.equal(list.templates.length, 2);
  assert.equal(list.templates.find(t => t.id === net.id).name, 'النت والتليفونات', 'FM edits a template another manager made');
  await assert.rejects(() => rx(ACC, 'save', { name: 'x', category: 'rent', amount: 1, day_of_month: 1, method: 'bank', reference: 'AA' }), /للمدير المالي أو السوبر أدمن/);
  await assert.rejects(() => rx(ACC, 'pause', { id: rent.id }), /للمدير المالي أو السوبر أدمن/);
  await assert.rejects(() => rx(REC, 'list'), /للحسابات بس/, 'reception sees nothing');
  await assert.rejects(() => rx(FM, 'save', { name: 'كاش', category: 'rent', amount: 10, day_of_month: 3, method: 'cash', reference: 'C1' }), /بنك أو إنستا باي/, 'no cash');
  await assert.rejects(() => rx(FM, 'save', { name: 'يوم 30', category: 'rent', amount: 10, day_of_month: 30, method: 'bank', reference: 'D30' }), /من 1 لـ 28/);
  await assert.rejects(() => rx(FM, 'save', { name: 'بند غلط', category: 'nope', amount: 10, day_of_month: 3, method: 'bank', reference: 'B1' }), /بند المصروف/);
  await db.exec('reset role'); await db.exec('set role anon'); await assert.rejects(() => db.query("select public.clinic_finance_recurring_expense('list','{}')"), /permission denied/); await db.exec('reset role');
  await as(FM); await assert.rejects(() => db.query('select clinic_finance.recurring_expenses_run()'), /permission denied/, 'the run is not callable from the app'); await db.exec('reset role');
  // pause / resume by the super admin
  const water = await rx(SA, 'save', { name: 'المية', category: 'water', amount: 300, day_of_month: 10, method: 'bank', reference: 'WTR' });
  await rx(SA, 'pause', { id: water.id });
  // the run: month M = this month
  const [y, mo] = new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }).split('-').map(Number), M = `${y}-${String(mo).padStart(2, '0')}`;
  const r1 = await run(M + '-04'); assert.deepEqual([r1.created, r1.failed], [1, 0], 'day 4: only the day-1 template (net) is due');
  const r2 = await run(M + '-20'); assert.deepEqual([r2.created, r2.failed], [1, 0], 'day 20: catch-up — rent (day 5) now, net not again, water paused');
  const r3 = await run(M + '-21'); assert.equal(r3.created, 0, 'never twice in a month');
  const reqs = await owner("select r.*, r.payload->>'template_id' tid from clinic_finance.requests r where r.payload->>'source' = 'recurring' order by r.created_at");
  assert.equal(reqs.length, 2);
  const rr = reqs.find(r => r.tid === rent.id);
  assert.equal(rr.status, 'pending'); assert.equal(rr.kind, 'general_expense'); assert.equal(rr.created_by, id(FM), 'requester = template owner');
  assert.equal(Number(rr.amount), 25000); assert.match(rr.reason, /^من قالب: إيجار المركز — إيجار شهري — شهر /); assert.equal(rr.evidence, 'RENT-' + M);
  assert.equal(rr.payload.method, 'bank'); assert.equal(rr.shift_id, null);
  // approval: the FM owner can't approve his own; the super admin posts it (Dr 5225 / Cr 1112)
  await as(FM); await assert.rejects(() => db.query("select public.clinic_finance_review_request($1,true,'المستند سليم')", [rr.id]), /طلبك بنفسك/);
  await as(SA); await db.query("select public.clinic_finance_review_request($1,true,'عقد الإيجار سليم')", [rr.id]);
  const posted = await owner("select l.account, l.debit, l.credit from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.source_id = $1 order by l.debit desc", [rr.id]);
  assert.deepEqual(posted.map(l => [l.account, Number(l.debit), Number(l.credit)]), [['5225', 25000, 0], ['1112', 0, 25000]], 'posted only after a different reviewer approved');
  // runs show in the list
  const l2 = await rx(FM, 'list'); const lr = l2.templates.find(t => t.id === rent.id);
  assert.equal(lr.runs[0].status, 'approved'); assert.equal(lr.owner_name, 'Test 3');
  // a failure is retried: inactive owner → last_error, no run; active again → created next day
  const gas = await rx(FM, 'save', { name: 'الغاز', category: 'gas', amount: 120, day_of_month: 2, method: 'bank', reference: 'GAS' });
  await owner('update admins set active = false where id = $1', [id(FM)]);
  const r4 = await run(M + '-22'); assert.deepEqual([r4.created, r4.failed], [0, 1]);
  assert.match((await owner('select last_error from clinic_finance.recurring_expenses where id = $1', [gas.id]))[0].last_error, /صاحب القالب مش نشط/);
  await owner('update admins set active = true where id = $1', [id(FM)]);
  const r5 = await run(M + '-23'); assert.deepEqual([r5.created, r5.failed], [1, 0], 'retried the next day');
  assert.equal((await owner('select last_error from clinic_finance.recurring_expenses where id = $1', [gas.id]))[0].last_error, null);
  // resume: the paused water template runs; next month everything again (once)
  await rx(SA, 'resume', { id: water.id }); assert.equal((await run(M + '-24')).created, 1);
  const N = new Date(Date.UTC(y, mo, 1)).toISOString().slice(0, 7);
  assert.equal((await run(N + '-28')).created, 4, 'next month: every active template once'); assert.equal((await run(N + '-28')).created, 0);
  // delete keeps the requests
  const before = (await owner("select count(*)::int n from clinic_finance.requests where payload->>'template_id' = $1", [water.id]))[0].n;
  await rx(FM, 'delete', { id: water.id });
  assert.equal((await owner("select count(*)::int n from clinic_finance.requests where payload->>'template_id' = $1", [water.id]))[0].n, before, 'delete keeps its requests');
  assert.equal((await rx(FM, 'list')).templates.length, 3);
  // rollback
  await owner('select 1'); await db.exec(fs.readFileSync(RB, 'utf8'));
  assert.equal((await owner("select count(*)::int n from cron.job where jobname = 'ssmpd-recurring-expenses-daily'"))[0].n, 0, 'job unscheduled');
  assert.equal((await owner("select to_regclass('clinic_finance.recurring_expenses') t"))[0].t, null);
  assert.equal((await owner("select count(*)::int n from clinic_finance.requests where payload->>'source' = 'recurring'"))[0].n, 8, 'created requests stay (4 this month + 4 next)');
  await owner('select 1'); await db.exec(mig); // applies again after the rollback
  console.log('PASS recurring expenses SQL: roles (FM / super manage, accountant reads, reception refused, run not callable), one pending request per template per month after its day + catch-up + never twice, owner = requester ≠ approver, retry after failure, delete keeps requests, rollback keeps requests');
})().catch(e => { console.error(e); process.exit(1); });
