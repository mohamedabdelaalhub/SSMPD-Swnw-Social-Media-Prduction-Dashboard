// ci:fast
// tests/recurring-expenses-live-rollback.sql must stay SELF-CONTAINED (docs/LIVE-TESTS.md): one begin, the body of
// supabase/migrations/20261209500000_recurring_expenses.sql pasted VERBATIM (without its own begin/commit), real-role checks with
// PASS/FAIL notices, rollback. This keeps the two files from drifting, then runs the live file on PGlite (finance chain + a pg_cron stub
// + admins signed in through request.jwt.claim.sub like the server) and reads its notices.
const fs = require('fs'), assert = require('node:assert/strict'), boot = require('./helpers/clinic-finance.cjs');
const MIG = 'supabase/migrations/20261209500000_recurring_expenses.sql', LIVE = 'tests/recurring-expenses-live-rollback.sql';
(async () => {
  const mig = fs.readFileSync(MIG, 'utf8'), live = fs.readFileSync(LIVE, 'utf8'), L = mig.split('\n'), bi = L.indexOf('begin;'), ci = L.lastIndexOf('commit;');
  assert(bi >= 0 && ci > bi, 'migration has begin/commit'); const body = L.slice(bi + 1, ci).join('\n');
  assert(live.includes(body), 'the live test carries the migration body verbatim (re-paste it after any change to the migration)');
  const lines = live.split('\n').map(x => x.trim());
  assert.equal(lines.filter(x => x === 'begin;').length, 1, 'one begin'); assert.equal(lines.filter(x => x === 'commit;').length, 0, 'no commit');
  assert.equal(lines.filter(x => x).pop(), 'rollback;', 'ends with rollback'); assert(live.indexOf('begin;') < live.indexOf(body), 'begin before the body');
  assert.match(live, /admin_extra_roles/); assert.match(live, /raise notice 'PASS all /); assert.match(live, /raise notice 'FAIL /);
  assert.match(live, /clinic_finance\.recurring_expenses_run\(today\)/, 'the run is called directly (no waiting for cron)');
  const x = await boot(['clinic_doctor_settlements', 'clinic_supplier_finance', 'clinic_bank_insurance', 'clinic_payroll_assets_tax', 'clinic_opening_reports', 'clinic_booking_advances', 'clinic_legacy_assets', 'clinic_register_directions_payments']);
  const { db } = x;
  await db.exec('reset role');
  await db.exec(`create schema if not exists cron; create table cron.job(jobid bigserial primary key, jobname text unique, schedule text, command text, active boolean default true);
    create function cron.schedule(n text, s text, c text) returns bigint language sql as $$ insert into cron.job(jobname, schedule, command) values (n, s, c) returning jobid $$;
    alter table admins add column if not exists user_id uuid, add column if not exists created_at timestamptz default now(); update admins set user_id = id;
    create table if not exists public.admin_extra_roles(admin_id uuid, role text); grant select on public.admin_extra_roles to authenticated;
    create or replace function my_admin_id() returns uuid language sql stable as $$ select coalesce(nullif(current_setting('test.admin', true), '')::uuid,
      (select a.id from admins a where a.user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid)) $$;
    insert into admins(id, name, role) values ('40000000-0000-4000-8000-000000000009', 'Test 9', 'super_admin'); update admins set user_id = id;`);
  await db.query("select set_config('test.admin', '', false)");
  try {
    const notes = []; await db.exec(live, { onNotice: n => notes.push(n.message) });
    const pass = notes.filter(n => n.startsWith('PASS')), fail = notes.filter(n => n.startsWith('FAIL'));
    assert.deepEqual(fail, [], 'live file checks: ' + fail.join(' | ')); assert(pass.some(n => n.startsWith('PASS all ')), 'overall PASS line'); assert(pass.length >= 10, 'every check reported: ' + pass.length);
    assert.equal((await db.query("select to_regclass('clinic_finance.recurring_expenses') t")).rows[0].t, null, 'rolled back: nothing kept');
    assert.equal((await db.query("select count(*)::int n from clinic_finance.requests where payload->>'source' = 'recurring'")).rows[0].n, 0);
    console.log('PASS recurring expenses live file: migration body verbatim, one begin → rollback, LIVE-TESTS actor snippet; on PGlite ' + pass.length + ' PASS notices, nothing kept.');
  } finally { await db.close(); }
})().catch(e => { console.error(e); process.exitCode = 1; });
