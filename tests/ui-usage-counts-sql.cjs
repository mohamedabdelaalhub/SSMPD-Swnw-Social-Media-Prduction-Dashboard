// ci:fast
// 20261205230000 click counts (owner 2026-12-04 «عدد الضغطات يظهر لي وللسوبر ادمن، ماشي موافق»): public.ui_usage_counts sums
// ui_usage_daily over every role/area for the last N days, only for super_admin (42501 for anyone else, no grant to anon).
// PGlite: migration, second apply refused, roles, window, cap, rollback + re-apply; the live-rollback test carries the whole body.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { PGlite } = require('@electric-sql/pglite');
const ROOT = path.join(__dirname, '..');
const M = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261205230000_ui_usage_counts.sql'), 'utf8');
const RB = fs.readFileSync(path.join(ROOT, 'supabase/rollbacks/20261205230000_ui_usage_counts.rollback.sql'), 'utf8');
const LIVE = fs.readFileSync(path.join(ROOT, 'tests/ui-usage-counts-live-rollback.sql'), 'utf8');
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated;
    create schema auth; create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    grant usage on schema auth to authenticated, anon; grant execute on function auth.uid() to authenticated, anon;
    create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid, role text, active boolean default true);
    create function public.is_super() returns boolean language sql security definer stable set search_path = public as $$
      select exists (select 1 from public.admins where user_id = auth.uid() and active and role = 'super_admin') $$;
    grant execute on function public.is_super() to authenticated;
    create table public.ui_usage_daily(day date not null default (now() at time zone 'Africa/Cairo')::date, role text not null, area text not null, element text not null, hits integer not null default 0, primary key (day, role, area, element));
    revoke all on public.ui_usage_daily from public, anon, authenticated;
    insert into public.admins(user_id, role) values ('00000000-0000-0000-0000-00000000000a', 'super_admin'), ('00000000-0000-0000-0000-00000000000b', 'reception'), ('00000000-0000-0000-0000-00000000000c', 'nursing'), ('00000000-0000-0000-0000-00000000000d', 'general_manager');
    insert into public.admins(user_id, role, active) values ('00000000-0000-0000-0000-00000000000e', 'super_admin', false);
    insert into public.ui_usage_daily(day, role, area, element, hits) values
      ((now() at time zone 'Africa/Cairo')::date, 'reception', 'reception', 'rxAction:confirm', 7),
      ((now() at time zone 'Africa/Cairo')::date, 'call_center', 'today', 'rxAction:confirm', 3),
      ((now() at time zone 'Africa/Cairo')::date - 5, 'reception', 'reception', 'rxAction:confirm', 10),
      ((now() at time zone 'Africa/Cairo')::date - 40, 'reception', 'reception', 'rxAction:confirm', 1000),
      ((now() at time zone 'Africa/Cairo')::date - 2, 'nursing', 'nursing', 'nhAction:vitals', 4),
      ((now() at time zone 'Africa/Cairo')::date, 'reception', 'reception', 'rxAction:cancel', 2);`);
  await db.exec(M);
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/, 'second apply refused');
  await db.exec('rollback');
  const as = async (sub, fn) => { await db.exec(`select set_config('request.jwt.claim.sub', '${sub}', false); set role authenticated`); try { return await fn(); } finally { await db.exec('reset role'); } };
  const counts = (keys, days) => db.query('select public.ui_usage_counts($1::text[], $2) r', [keys, days]).then(r => r.rows[0].r);
  const KEYS = ['rxAction:confirm', 'nhAction:vitals', 'rxAction:reschedule'];
  // super_admin: summed over roles/areas, within 30 days, only asked keys; missing keys absent (client shows 0)
  assert.deepEqual(await as('00000000-0000-0000-0000-00000000000a', () => counts(KEYS, 30)), { 'rxAction:confirm': 20, 'nhAction:vitals': 4 });
  assert.deepEqual(await as('00000000-0000-0000-0000-00000000000a', () => counts(KEYS, 1)), { 'rxAction:confirm': 10 }, '1 day window');
  assert.deepEqual(await as('00000000-0000-0000-0000-00000000000a', () => counts(KEYS, 9999)), { 'rxAction:confirm': 1020, 'nhAction:vitals': 4 }, 'capped at 90 days');
  assert.deepEqual(await as('00000000-0000-0000-0000-00000000000a', () => counts([], 30)), {}, 'empty list');
  await assert.rejects(() => as('00000000-0000-0000-0000-00000000000a', () => counts(Array.from({ length: 201 }, (_, i) => 'k' + i), 30)), /too many/);
  // every other role (and an inactive super_admin) is refused
  for (const sub of ['b', 'c', 'd', 'e']) await assert.rejects(() => as('00000000-0000-0000-0000-00000000000' + sub, () => counts(KEYS, 30)), e => e.code === '42501', 'refused ' + sub);
  await db.exec("select set_config('request.jwt.claim.sub', '', false)");
  await db.exec('set role anon');
  await assert.rejects(() => counts(KEYS, 30), /permission denied/, 'anon has no execute');
  await db.exec('reset role');
  // nothing written
  assert.equal((await db.query('select sum(hits)::int n from public.ui_usage_daily')).rows[0].n, 1026);
  // rollback + re-apply
  await db.exec(RB);
  assert.equal((await db.query("select to_regprocedure('public.ui_usage_counts(text[],integer)') r")).rows[0].r, null);
  await db.exec(M);
  // the live-rollback test carries the whole migration body and ends in ROLLBACK
  const body = M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('commit;')).replace("notify pgrst, 'reload schema';\n", '');
  assert.ok(LIVE.includes(body.trim()), 'live test carries the migration body');
  assert.match(LIVE.trim(), /rollback;$/);
  for (const s of ['super_admin', 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb', 'insufficient_privilege']) assert.ok(LIVE.includes(s), s);
  console.log('PASS ui_usage_counts: super_admin only (42501 for reception / nursing / GM / inactive), summed over roles and areas, 1..90 day window, 200-key cap, read-only, rollback + re-apply, live test carries the body.');
})().catch(e => { console.error(e); process.exit(1); });
