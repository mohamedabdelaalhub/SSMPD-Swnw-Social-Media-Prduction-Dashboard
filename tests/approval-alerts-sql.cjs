// ci:fast
// RCM phase 1e — day-7 / day-12 alerts + «حركات اليوم» items (20261213400000, PGlite, check_function_bodies on), on top of the real
// 20261213100000/200000/300000 and the shared stand-ins (tests/helpers/approval-cases-pglite.cjs):
//   - the staff_notifications kind list is rebuilt from the live one (old kinds kept) + 'rcm_approval_age'
//   - sweep: day 6 nothing; day 7 → accountant; day 12 → accountant + financial manager; day 16 / cancelled / not performed → nothing;
//     each case each level ONCE (second run sends nothing); another branch's accountant gets nothing; no accountant → the financial manager
//   - the notice has counts only (no file number, no patient name)
//   - day summary: cashier = the cases of his shift, amounts shown; other cashier's shift refused; manager = the whole branch;
//     converted / bank refunds / late counted in the period; customer service = counts only; period checks
//   - pg_cron job scheduled; rollback restores the kind list, drops everything, deletes the notices, unschedules; re-apply works
//   - the live dry-run carries the body verbatim and ends in ROLLBACK; its DO blocks compile
const fs = require('fs'), assert = require('node:assert/strict');
const H = require('./helpers/approval-cases-pglite.cjs');
const { U, WS, BR, REC, REC2, ACC, FM, FM2, SUP, CS, ACC2, PAT, PAT2, boot, as, one, val, err, execErr, scenario } = H;
const MIG = fs.readFileSync('supabase/migrations/20261213100000_rcm_approval_cases.sql', 'utf8');
const MIG2 = fs.readFileSync('supabase/migrations/20261213200000_rcm_approval_case_json_volatile.sql', 'utf8');
const MIG3 = fs.readFileSync('supabase/migrations/20261213300000_rcm_case_json_refund_me.sql', 'utf8');
const MIG4 = fs.readFileSync('supabase/migrations/20261213400000_rcm_alerts_daily.sql', 'utf8');
const RB4 = fs.readFileSync('supabase/rollbacks/20261213400000_rcm_alerts_daily.rollback.sql', 'utf8');
const LIVE = fs.readFileSync('tests/approval-alerts-live-rollback.sql', 'utf8');
const BR2 = '00000000-0000-4000-8000-000000000003';
const KIND_CHECK = `CHECK ((kind = ANY (ARRAY['booking_today'::text, 'arrived'::text, 'assistant_request'::text, 'treasury_reminder'::text])))`;
const EXTRA = `
create table public.inventory_branches(id uuid primary key);
insert into public.inventory_branches values ('${BR}'), ('${BR2}');
create table public.admin_branches(admin_id uuid, branch_id uuid, primary key (admin_id, branch_id));
create function public.default_branch_id() returns uuid language sql stable as $$ select '${BR}'::uuid $$;
create table public.staff_notifications(id uuid primary key default gen_random_uuid(), recipient_admin_id uuid not null references public.admins(id), kind text not null,
  appointment_id uuid, archive_patient_id uuid, title text not null check (length(title) <= 200), created_at timestamptz not null default now(), read_at timestamptz, request_id uuid,
  constraint staff_notifications_kind_check ${KIND_CHECK});
create table clinic_finance.shifts(id uuid primary key, cashier_id uuid, register_id uuid, opened_at timestamptz default now(), closed_at timestamptz, status text default 'open');
create table clinic_reception.shifts(id uuid primary key, finance_shift_id uuid);
alter table clinic_reception.payments add column shift_id uuid;
create schema cron;
create table cron.job(jobid serial, jobname text unique, schedule text, command text);
create function cron.schedule(n text, s text, c text) returns bigint language sql as $$
  insert into cron.job(jobname, schedule, command) values (n, s, c) on conflict (jobname) do update set schedule = excluded.schedule, command = excluded.command returning jobid::bigint $$;
create function cron.unschedule(n text) returns boolean language sql as $$ delete from cron.job where jobname = n returning true $$;
`;
const sweep = async (db, day) => (await one(db, `select clinic_reception.approval_alerts_sweep(${day ? `'${day}'::date` : 'null'}) r`)).r;
const sum = async (db, a = {}) => (await one(db, `select public.clinic_rcm_day_summary($1::uuid, $2::date, $3::date, $4::uuid) r`, [a.shift || null, a.from || null, a.to || null, a.cashier || null])).r;
const sumErr = (db, a = {}) => err(db, `select public.clinic_rcm_day_summary($1::uuid, $2::date, $3::date, $4::uuid)`, [a.shift || null, a.from || null, a.to || null, a.cashier || null]);
const notes = async (db, who) => (await db.query(`select title from public.staff_notifications where kind = 'rcm_approval_age' and recipient_admin_id = $1 order by created_at`, [who])).rows.map(r => r.title);

async function fresh() {
  const db = await boot();
  await db.exec(EXTRA); await db.exec(MIG); await db.exec(MIG2); await db.exec(MIG3);
  return db;
}

(async () => {
  const db = await fresh();
  const kindBefore = await val(db, `select pg_get_constraintdef(oid) from pg_constraint where conname = 'staff_notifications_kind_check'`);
  await db.exec(MIG4);
  assert.match(await execErr(db, MIG4), /تم تطبيق هذا الملف من قبل/);
  const kindAfter = await val(db, `select pg_get_constraintdef(oid) from pg_constraint where conname = 'staff_notifications_kind_check'`);
  for (const k of ['booking_today', 'arrived', 'assistant_request', 'treasury_reminder', 'rcm_approval_age']) assert.ok(kindAfter.includes(`'${k}'`), 'kind kept/added: ' + k);
  assert.equal(await val(db, `select command from cron.job where jobname = 'rcm-approval-alerts-daily'`), 'select clinic_reception.approval_alerts_sweep()');
  assert.equal(await val(db, `select schedule from cron.job where jobname = 'rcm-approval-alerts-daily'`), '5 7 * * *');

  // ACC2 works in the other branch only
  await db.exec(`insert into public.admin_branches values ('${ACC2}', '${BR2}')`);
  const day = await val(db, `select clinic_reception.rcm_today()::text`);
  const A6 = await scenario(db, { daysAgo: 6, patient: PAT });
  const B7 = await scenario(db, { daysAgo: 7, patient: PAT2 });
  const C12 = await scenario(db, { daysAgo: 12, patient: PAT });
  const D16 = await scenario(db, { daysAgo: 16, patient: PAT2 });
  const E8 = await scenario(db, { daysAgo: 8, patient: PAT });
  await db.query(`update clinic_reception.approval_cases set status = 'cancelled' where id = $1`, [E8.caseId]);
  const F = await scenario(db, { patient: PAT2 });     // not performed yet
  assert.ok([A6, B7, C12, D16, E8, F].every(x => x.caseId), 'six cases');

  // ---------- sweep: reception / accountant cannot run it (service role / cron only)
  await as(db, REC);
  assert.equal(await val(db, `select has_function_privilege('authenticated', 'clinic_reception.approval_alerts_sweep(date)', 'execute')`), false);
  assert.equal(await val(db, `select has_function_privilege('service_role', 'clinic_reception.approval_alerts_sweep(date)', 'execute')`), true);
  let s = await sweep(db, day);
  assert.equal(s.new_alerts, 3, 'B7·7, C12·7, C12·12');
  assert.equal(s.notifications, 3, 'accountant (1) + two financial managers');
  const acc = await notes(db, ACC);
  assert.equal(acc.length, 1); assert.match(acc[0], /2 حالة عدّت 7 أيام/); assert.match(acc[0], /بعد 3 يوم/); assert.match(acc[0], /موافقات التأمين والأعمار/);
  assert.ok(!/P-2026|مريض/.test(acc[0]), 'no file number / patient in the notice');
  assert.equal((await notes(db, ACC2)).length, 0, 'other branch accountant: nothing');
  for (const f of [FM, FM2]) { const n = await notes(db, f); assert.equal(n.length, 1); assert.match(n[0], /1 حالة عدّت 12 أيام/); }
  for (const x of [REC, REC2, SUP, CS]) assert.equal((await notes(db, x)).length, 0, 'nobody else');
  assert.deepEqual((await db.query(`select case_id, level from clinic_reception.approval_case_alerts order by level, case_id`)).rows.map(r => [r.case_id, r.level]).sort(),
    [[B7.caseId, 7], [C12.caseId, 7], [C12.caseId, 12]].sort());
  // second run: nothing new
  s = await sweep(db, day);
  assert.deepEqual([s.new_alerts, s.notifications], [0, 0]);
  // the next day: day 6 → day 7 for A6; no accountant active → the financial manager gets level 7
  await db.exec(`update public.admins set active = false where id = '${ACC}'`);
  const next = await val(db, `select (clinic_reception.rcm_today() + 1)::text`);
  s = await sweep(db, next);
  assert.equal(s.new_alerts, 1, 'only A6 reaches day 7'); assert.equal(s.notifications, 2, 'no accountant → both financial managers');
  for (const f of [FM, FM2]) assert.match((await notes(db, f)).pop(), /1 حالة عدّت 7 أيام/);
  await db.exec(`update public.admins set active = true where id = '${ACC}'`);

  // ---------- «حركات اليوم» items
  const FS1 = U(801), FS2 = U(802), RS1 = U(811), RS2 = U(812);
  await db.exec(`insert into clinic_finance.shifts(id, cashier_id) values ('${FS1}', '${REC}'), ('${FS2}', '${REC2}');
                 insert into clinic_reception.shifts values ('${RS1}', '${FS1}'), ('${RS2}', '${FS2}')`);
  for (const [x, rs] of [[A6, RS1], [B7, RS1], [C12, RS1], [D16, RS2]]) {
    await db.query(`update clinic_reception.payments set shift_id = $2 where id = $1`, [x.pay, rs]);
    await db.query(`insert into clinic_reception.approval_case_payments(case_id, payment_id, amount, linked_by) values ($1, $2, 1500, $3)`, [x.caseId, x.pay, REC]);
  }
  await db.query(`update clinic_reception.approval_cases set status = 'approved', approved_at = now(), payer_share = 1000 where id = $1`, [C12.caseId]);
  await db.query(`update clinic_reception.approval_cases set status = 'late_rejected', late_attempt_at = now() where id = $1`, [D16.caseId]);
  const rq = (await one(db, `insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by, status) values ($1, 'approval_refund', $2, 300, '{}', 'رد', '-', $3, 'approved') returning id`, [WS, C12.caseId, REC])).id;
  await db.query(`insert into clinic_reception.approval_case_refunds(case_id, workspace_id, request_id, amount, status, case_status_before, requested_by, paid_by, paid_at, transferred_on)
                  values ($1, $2, $3, 300, 'paid', 'approved', $4, $5, now(), clinic_reception.rcm_today())`, [C12.caseId, WS, rq, REC, ACC]);
  await as(db, REC);
  let d = await sum(db);
  assert.equal(d.whole, false); assert.equal(d.amounts, true); assert.equal(d.from, day); assert.equal(d.to, day);
  assert.deepEqual([d.pending.count, Number(d.pending.total)], [2, 3000], 'cashier: A6 + B7 still waiting');
  assert.deepEqual([d.converted.count, Number(d.converted.total)], [1, 1000]);
  assert.deepEqual([d.refunds.count, Number(d.refunds.total)], [1, 300]);
  assert.deepEqual([d.late.count, d.late.open_total], [0, 0], 'the late case is in the other shift');
  assert.deepEqual([d.age.d7, d.age.d12], [1, 0]);
  assert.equal(d.started.count, 3);
  await as(db, REC2);
  assert.match(await sumErr(db, { shift: FS1 }), /الوردية مش متاحة لك/);
  assert.equal((await sum(db, { shift: FS2 })).late.count, 1);
  await as(db, FM);
  d = await sum(db);
  assert.equal(d.whole, true);
  assert.deepEqual([d.pending.count, Number(d.pending.total)], [3, 3000], 'manager: A6, B7, F (no cash yet)');
  assert.deepEqual([d.late.count, d.late.open_total, d.started.count], [1, 1, 6]);
  assert.equal((await sum(db, { shift: FS2 })).pending.count, 0, 'manager with a shift: only that shift');
  d = await sum(db, { from: next, to: next });
  assert.deepEqual([d.from, d.to, d.converted.count], [next, next, 0]);
  assert.match(await sumErr(db, { from: day }), /فترة صحيحة/);
  assert.match(await sumErr(db, { from: '2026-01-01', to: '2026-03-01' }), /٣١/);
  await as(db, CS);
  d = await sum(db);
  assert.equal(d.amounts, false); assert.equal(d.pending.total, null); assert.equal(d.refunds.total, null); assert.equal(d.converted.total, null);
  await as(db, '');
  assert.match(await sumErr(db), /سجل الدخول/);

  // ---------- rollback (fresh database) restores the kind list and removes everything; re-apply works
  const db2 = await fresh();
  await db2.exec(MIG4);
  await db2.exec(`insert into public.staff_notifications(recipient_admin_id, kind, title) values ('${FM}', 'rcm_approval_age', 'x'), ('${FM}', 'arrived', 'y')`);
  await db2.exec(RB4);
  assert.equal(await val(db2, `select pg_get_constraintdef(oid) from pg_constraint where conname = 'staff_notifications_kind_check'`), kindBefore);
  assert.equal(await val(db2, `select count(*)::int from public.staff_notifications`), 1, 'only the rcm notices deleted');
  assert.equal(await val(db2, `select count(*)::int from cron.job where jobname = 'rcm-approval-alerts-daily'`), 0);
  assert.equal(await val(db2, `select to_regclass('clinic_reception.approval_case_alerts')::text`), null);
  assert.equal(await val(db2, `select to_regprocedure('public.clinic_rcm_day_summary(uuid,date,date,uuid)')::text`), null);
  assert.match(await execErr(db2, RB4), /مش متطبّق/);
  await db2.exec(MIG4);

  // ---------- the live dry-run carries the body verbatim and ends in ROLLBACK; its DO blocks compile
  const body = MIG4.split('-- >>> body (copied verbatim into tests/approval-alerts-live-rollback.sql) >>>')[1].split('-- <<< body end <<<')[0];
  assert.ok(LIVE.includes(body), 'live test has the body verbatim');
  assert.match(LIVE.trim(), /rollback;$/i); assert.ok(!/\bcommit\s*;/i.test(LIVE), 'no commit in the live test');
  assert.ok(!/cron\.schedule/.test(LIVE), 'the live dry-run does not schedule the job');
  const doBodies = [...LIVE.split('-- <<< body end <<<')[1].matchAll(/do \$\$([\s\S]*?)\$\$;/g)].map(m => m[1]);
  assert.equal(doBodies.length, 1);
  for (const [i, dd] of doBodies.entries()) await db2.exec('create function pg_temp.live_do_' + i + '() returns void language plpgsql as $lv$' + dd + '$lv$;');

  console.log('PASS approval alerts (mig 20261213400000, PGlite): kind list rebuilt (old kinds kept), day 7 → accountant of the branch, day 12 → financial managers, day 6 / 16 / cancelled / not performed → nothing, once per case per level, no accountant → FM, no patient data in the notice, sweep service-role only; «حركات اليوم» items per shift / whole branch / counts-only, period checks; cron job; rollback exact; live test verbatim + compiles');
})().catch(e => { console.error(e); process.exit(1); });
