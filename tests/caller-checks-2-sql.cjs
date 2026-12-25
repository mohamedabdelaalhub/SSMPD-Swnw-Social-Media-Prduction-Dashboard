// ci:fast
// 20261224010000: the six stock helpers stay closed to clients, and the four patched functions refuse an account with no staff row.
const fs = require('fs'), path = require('path'), assert = require('assert');
const { PGlite } = require('@electric-sql/pglite');
const root = path.join(__dirname, '..'), dir = path.join(root, 'supabase', 'migrations'), NAME = '20261224010000_caller_checks_2.sql';
const read = f => fs.readFileSync(path.join(root, f), 'utf8');
const HELPERS = ['inventory_allocate', 'inventory_allocate_at', 'inventory_available', 'inventory_lot_remaining', 'inventory_location_balance', 'inventory_location_cost'];
const names = '(' + HELPERS.join('|') + ')';
// no later migration may grant them, put them in a quoted grant list, or drop them (a re-created function is granted by default)
const reopen = new RegExp(`grant[^;]*\\b${names}\\s*\\(|'public\\.${names}\\([^']*\\)'|drop\\s+function[^;]*\\b${names}\\b`, 'i');
for (const f of fs.readdirSync(dir).filter(f => f.endsWith('.sql') && f > NAME)) assert(!reopen.test(read('supabase/migrations/' + f).replace(/--[^\n]*/g, '')), f + ' opens a closed stock helper again');
assert(reopen.test(read('supabase/migrations/20261125180000_lock_readonly_definers.sql')), 'the guard sees the file that reopened them');

// the real bodies of the patched functions, from the files that define them
const fn = (file, head) => { const s = read(file), i = s.indexOf(head), m = /\bas\s+(\$\w*\$)/i.exec(s.slice(i)); assert(i >= 0 && m, head);
  const end = s.indexOf(m[1], i + m.index + m[0].length) + m[1].length; return s.slice(i, end) + ';'; };
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create role service_role;
    create schema clinic_reception; create schema clinic_finance; create schema auth;
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('t.me', true), '')::uuid $$;
    create function public.my_role() returns text language sql stable as $$ select nullif(current_setting('t.role', true), '') $$;
    create function public.is_super() returns boolean language sql stable as $$ select false $$;
    create table public.admins(id uuid, name text, has_archive_view_only boolean, active boolean);
    insert into public.admins values (gen_random_uuid(), 'D', true, true);
    create table public.ai_clip_settings(enabled boolean, auto_enqueue boolean, monthly_budget_egp numeric, usd_to_egp numeric, default_model text, clip_seconds int);
    create table public.ai_clip_prices(model text, usd_per_second numeric);
    create table public.ai_clip_jobs(id uuid, content_id uuid, title text, source text, status text, model text, seconds int, error text, drive_url text, est_cost_usd numeric, usd_to_egp_at_submit numeric, created_at timestamptz, completed_at timestamptz);
    create function public.ai_clip_month_spent_egp() returns numeric language sql as $$ select 0::numeric $$;
    create table public.video_jobs(id uuid, content_id uuid, status text); create table public.video_cover_candidates(id uuid, job_id uuid);
    create table clinic_reception.source_fixes(id uuid, status text, needs_owner boolean); create table clinic_reception.visits(id uuid, workspace_id uuid);
    create table clinic_finance.employee_debts(id uuid);
    create function clinic_finance.is_owner_override() returns boolean language sql as $$ select false $$;
    create function clinic_reception.source_fix_before_age_gate(uuid, text, jsonb) returns jsonb language sql as $$ select '{"inner":true}'::jsonb $$;
    create function clinic_finance.employee_debt_before_arrival(text, jsonb) returns jsonb language sql as $$ select '{"inner":true}'::jsonb $$;
    grant usage on schema public to authenticated;`);
  for (const h of HELPERS) {
    const args = { inventory_allocate: 'uuid,numeric', inventory_allocate_at: 'uuid,uuid,numeric,boolean,uuid', inventory_available: 'uuid', inventory_lot_remaining: 'uuid',
      inventory_location_balance: 'uuid,uuid,uuid,boolean', inventory_location_cost: 'uuid,uuid,uuid,boolean' }[h];
    await db.exec(`create function public.${h}(${args}) returns int language sql security definer as $$ select 1 $$; revoke all on function public.${h}(${args}) from public; grant execute on function public.${h}(${args}) to authenticated, service_role;`);
  }
  await db.exec(fn('supabase/live-capture/20261107_public_a.sql', 'CREATE OR REPLACE FUNCTION public.ai_clip_overview(').replace('public.ai_clip_overview(', 'public.ai_clip_overview_before_money_scope('));
  await db.exec(fn('supabase/migrations/20260908_video_cover_candidates.sql', 'create or replace function public.select_video_cover('));
  await db.exec(fn('supabase/migrations/20261206700000_accounting_corrections.sql', 'create function public.clinic_reception_source_fix('));
  await db.exec(fn('supabase/migrations/20261208150000_employee_debt_at_arrival.sql', 'create function public.clinic_finance_employee_debt('));
  await db.exec(fn('supabase/migrations/20261027214801_restrict_staff_directory_rpc.sql', 'CREATE OR REPLACE FUNCTION public.list_active_sono_doctors('));
  await db.exec(`create schema ro_inner; alter function public.clinic_finance_employee_debt(text, jsonb) set schema ro_inner;
    create function public.clinic_finance_employee_debt(p_action text, p jsonb default '{}') returns jsonb language plpgsql security definer as $$ begin return ro_inner.clinic_finance_employee_debt(p_action, p); end $$;`);
  const dry = read('tests/caller-checks-2-live-rollback.sql'), mig = read('supabase/migrations/' + NAME);
  assert(dry.includes(mig.slice(mig.indexOf('begin;\n') + 7, mig.indexOf('notify pgrst'))), 'the dry run carries the migration');
  // the one-file dry run works on the state before the migration and leaves nothing behind
  await db.exec(`create function public.ai_clip_overview(p uuid) returns jsonb language sql security definer as $$ select public.ai_clip_overview_before_money_scope(p) $$;`);
  const grid = (await db.exec(dry)).filter(r => r.fields.some(f => f.name === 'check_name')).pop().rows;
  assert.strictEqual(grid.length, 11);
  assert(grid.every(r => r.ok), JSON.stringify(grid.filter(r => !r.ok)));
  assert.strictEqual((await db.query(`select has_function_privilege('authenticated', 'public.inventory_allocate(uuid,numeric)', 'execute') a`)).rows[0].a, true, 'rolled back');
  await db.exec(read('supabase/migrations/' + NAME));
  const doctors = async () => (await db.query('select count(*)::int n from public.list_active_sono_doctors()')).rows[0].n;
  assert.strictEqual(await doctors(), 0, 'no staff row, no names');

  const can = async h => (await db.query(`select bool_or(has_function_privilege('authenticated', oid, 'execute')) a, bool_and(has_function_privilege('service_role', oid, 'execute')) s from pg_proc where proname = $1`, [h])).rows[0];
  for (const h of HELPERS) assert.deepStrictEqual(await can(h), { a: false, s: true }, h);
  const call = async sql => { try { return (await db.query(sql)).rows[0]; } catch (e) { return e.message; } };
  const calls = { overview: 'select public.ai_clip_overview_before_money_scope(null) r', cover: 'select public.select_video_cover(gen_random_uuid(), gen_random_uuid()) r',
    fix: `select public.clinic_reception_source_fix(null, 'list', '{}') r`, debt: `select public.clinic_finance_employee_debt('mine', '{}') r` };
  assert.match(await call(calls.overview), /Not allowed/);
  assert.match(await call(calls.cover), /غير مسموح/);
  assert.match(await call(calls.fix), /سجل الدخول/);
  assert.match(await call(calls.debt), /سجل الدخول/);
  // staff: same answers as before
  await db.exec(`set t.me = '00000000-0000-4000-8000-000000000009'; set t.role = 'designer';`);
  assert.strictEqual(await doctors(), 1);
  const ov = await call(calls.overview); assert(ov.r && ov.r.jobs, String(ov));
  assert.match(await call(calls.cover), /غير مسموح/);
  await db.exec(`set t.role = 'page_manager';`);
  assert.match(await call(calls.cover), /الفيديو غير موجود/);
  assert.deepStrictEqual((await call(calls.fix)).r, { inner: true });
  assert.deepStrictEqual((await call(calls.debt)).r, { inner: true });
  await db.exec(read('supabase/rollbacks/20261224010000_caller_checks_2.rollback.sql'));
  for (const h of HELPERS) assert.strictEqual((await can(h)).a, true, 'rollback ' + h);
  await db.exec(`reset t.me; reset t.role;`);
  assert.deepStrictEqual((await call(calls.debt)).r, { inner: true }, 'rollback restores the body');
  console.log('caller-checks-2-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
