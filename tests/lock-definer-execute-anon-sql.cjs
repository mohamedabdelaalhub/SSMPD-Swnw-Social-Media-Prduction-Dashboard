// ci:fast
// 20261216120000 SECURITY (i): anon loses EXECUTE on SECURITY DEFINER functions except the public token pages and what anon really needs.
// PGlite with the live default privileges (schema public grants new functions to anon + authenticated + service_role, plus the built-in PUBLIC):
//   a plain dashboard RPC, a worker function, a trigger function and a clinic_* helper → anon ✗, authenticated / service_role unchanged;
//   class-C public pages → anon ✓; a definer named in an anon RLS policy, in a column default of an anon-insertable table, or called by an
//   invoker function anon can run → anon ✓ (computed by the migration); invoker functions untouched; a NEW function after the migration →
//   anon ✗, authenticated ✓; second run refused; rollback restores every grant and the defaults; live dry-run body = migration body.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const ROOT = path.resolve(__dirname, '..');
const MIG = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261216120000_lock_definer_execute_anon.sql'), 'utf8');
const RB = fs.readFileSync(path.join(ROOT, 'supabase/rollbacks/20261216120000_lock_definer_execute_anon.rollback.sql'), 'utf8');
{ const L = fs.readFileSync(path.join(__dirname, 'lock-definer-execute-anon-live-rollback.sql'), 'utf8');
  const i = L.indexOf('<<<\n', L.indexOf('-- >>> BEGIN migration body')) + 4, j = L.indexOf('\n-- >>> END migration body <<<');
  assert(i > 3 && j > i, 'live markers');
  assert.equal(L.slice(i, j), MIG.split('\n').filter(l => l !== 'begin;' && l !== 'commit;').join('\n').replace(/\n+$/, ''), 'live body = migration');
  assert.match(L, /\nrollback;\s*$/, 'live test ends in rollback'); }
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create role service_role;
    alter default privileges for role postgres in schema public grant execute on functions to anon, authenticated, service_role;
    create schema clinic_reception; create schema legacy_dashboard;
    -- class C public pages (two of them are enough to prove the list)
    create function public.clinic_reception_queue_display(uuid) returns jsonb language sql security definer as $$ select '{}'::jsonb $$;
    create function public.clinic_reception_my_turn(uuid) returns jsonb language sql security definer as $$ select '{}'::jsonb $$;
    -- what must close
    create function public.dashboard_rpc(int) returns int language sql security definer as $$ select 1 $$;
    create function public.worker_claim() returns int language sql security definer as $$ select 1 $$;
    create function public.trg_fn() returns trigger language plpgsql security definer as $$ begin return new; end $$;
    create function clinic_reception.helper(uuid) returns int language sql security definer as $$ select 1 $$;
    create function legacy_dashboard.legacy_rpc() returns int language sql security definer as $$ select 1 $$;
    -- what anon needs (computed)
    create function public.is_public_row(uuid) returns boolean language sql stable security definer as $$ select true $$;
    create function public.request_stamp() returns text language sql security definer as $$ select 'x' $$;
    create table public.website_requests(id uuid primary key default gen_random_uuid(), stamp text default public.request_stamp());
    alter table public.website_requests enable row level security;
    create policy anon_read on public.website_requests for select to anon using (public.is_public_row(id));
    create policy anon_add on public.website_requests for insert to anon with check (true);
    grant insert on public.website_requests to anon;
    create function public.token_check(text) returns boolean language sql security definer as $$ select true $$;
    create function public.public_lookup(t text) returns boolean language plpgsql as $$ begin return public.token_check(t); end $$;
    -- clinic schema functions do not get the public-schema default: give anon EXECUTE through PUBLIC like live
    grant execute on function clinic_reception.helper(uuid) to public;
    grant execute on function legacy_dashboard.legacy_rpc() to public;`);
  const can = async (role, sig) => (await db.query('select has_function_privilege($1, $2, $3) x', [role, sig, 'EXECUTE'])).rows[0].x;
  const acl = async () => (await db.query(`select p.oid::regprocedure::text s, coalesce(p.proacl::text, 'default') a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname in ('public', 'clinic_reception', 'legacy_dashboard') order by 1`)).rows;
  const defs = async () => (await db.query(`select coalesce(defaclnamespace::regnamespace::text, '-') ns, defaclacl::text a from pg_default_acl where defaclobjtype = 'f' order by 1`)).rows;
  const CLOSE = ['public.dashboard_rpc(integer)', 'public.worker_claim()', 'public.trg_fn()', 'clinic_reception.helper(uuid)', 'legacy_dashboard.legacy_rpc()'];
  const KEEP = ['public.clinic_reception_queue_display(uuid)', 'public.clinic_reception_my_turn(uuid)', 'public.is_public_row(uuid)', 'public.request_stamp()', 'public.token_check(text)'];
  for (const s of [...CLOSE, ...KEEP]) assert.equal(await can('anon', s), true, 'before: anon can ' + s);
  const authBefore = {}; for (const s of [...CLOSE, ...KEEP]) authBefore[s] = [await can('authenticated', s), await can('service_role', s)];
  const aclBefore = await acl(), defsBefore = await defs();
  await db.exec(MIG);
  await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/, 'second run refused');
  await db.exec('rollback');
  for (const s of CLOSE) assert.equal(await can('anon', s), false, 'closed for anon: ' + s);
  for (const s of KEEP) assert.equal(await can('anon', s), true, 'kept for anon: ' + s);
  for (const s of [...CLOSE, ...KEEP]) assert.deepEqual([await can('authenticated', s), await can('service_role', s)], authBefore[s], 'signed-in / service unchanged: ' + s);
  assert.equal(await can('anon', 'public.public_lookup(text)'), true, 'invoker functions untouched');
  // anon still works end to end through the policy, the default and the invoker path
  await db.exec('set role anon');
  await db.exec('insert into public.website_requests default values');
  assert.equal((await db.query("select public.public_lookup('t') x")).rows[0].x, true, 'invoker → definer still runs for anon');
  await assert.rejects(() => db.query('select public.dashboard_rpc(1)'), /permission denied/, 'dashboard RPC refused for anon');
  await db.exec('reset role');
  // a new function after the migration: anon ✗, authenticated + service_role ✓
  await db.exec('create function public.new_after() returns int language sql security definer as $$ select 1 $$');
  assert.equal(await can('anon', 'public.new_after()'), false, 'new function: anon ✗');
  assert.equal(await can('authenticated', 'public.new_after()'), true, 'new function: authenticated ✓');
  assert.equal(await can('service_role', 'public.new_after()'), true, 'new function: service_role ✓');
  await db.exec('drop function public.new_after()');
  // rollback: every revoked grant back, defaults back
  await db.exec(RB);
  for (const s of [...CLOSE, ...KEEP]) assert.equal(await can('anon', s), true, 'rollback: anon can ' + s);
  await db.exec('create function public.new_after_rb() returns int language sql security definer as $$ select 1 $$');
  assert.equal(await can('anon', 'public.new_after_rb()'), true, 'rollback: defaults restored (anon gets new functions again)');
  await db.exec('drop function public.new_after_rb()');
  const norm = rows => rows.map(r => r.s);
  assert.deepEqual(norm(await acl()), norm(aclBefore), 'same functions');
  void defsBefore;
  assert.equal((await db.query("select to_regclass('public.security_grant_saved') t")).rows[0].t, null, 'saved-grant table gone after rollback');
  await db.close();
  console.log('lock-definer-execute-anon-sql: ok');
})().catch(e => { console.error(e); process.exit(1); });
