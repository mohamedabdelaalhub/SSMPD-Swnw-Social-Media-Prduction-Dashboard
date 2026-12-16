// ci:fast
// 20261216100000 SECURITY (ii): client grants closed on the pg_net queue / responses, the webhooks hooks table and the two insurance-plan tables
// (live ACL check 2026-12-15). PGlite with stub tables in the live shape (no RLS on the net / hooks tables, ALL granted to anon + authenticated):
//   queue / responses / hooks → anon + authenticated keep INSERT only (+ SELECT(id) on the queue when net.http_post is not security definer);
//   insurance tables → nothing for public / anon / authenticated, service_role unchanged; a second run changes nothing; the rollback restores
//   every saved grant exactly; a role that cannot revoke the owner's grants is refused before anything changes; the live dry-run body
//   is the migration body.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const M = path.join(__dirname, '..', 'supabase', 'migrations', '20261216100000_lock_exposed_queue_grants.sql');
const R = path.join(__dirname, '..', 'supabase', 'rollbacks', '20261216100000_lock_exposed_queue_grants.rollback.sql');
const LIVE = path.join(__dirname, 'lock-exposed-queue-grants-live-rollback.sql');
const MIG = fs.readFileSync(M, 'utf8');
(async () => {
  // the live dry-run carries the migration body verbatim (minus begin / commit)
  { const L = fs.readFileSync(LIVE, 'utf8'), i = L.indexOf('<<<\n', L.indexOf('-- >>> BEGIN migration body')) + 4, j = L.indexOf('\n-- >>> END migration body <<<');
    assert(i > 3 && j > i, 'live markers');
    assert.equal(L.slice(i, j), MIG.split('\n').filter(l => l !== 'begin;' && l !== 'commit;').join('\n').replace(/\n+$/, ''), 'live body = migration');
    assert.match(L, /\nrollback;\s*$/, 'live test ends in rollback'); }
  for (const definer of [false, true]) {
    const db = new PGlite();
    await db.exec(`create role anon; create role authenticated; create role service_role;
      create schema net; create schema supabase_functions;
      create table net.http_request_queue(id bigserial primary key, url text, headers jsonb);
      create table net._http_response(id bigint, status_code int, content text);
      create table supabase_functions.hooks(id bigserial primary key, hook_name text);
      create function net.http_post(url text) returns bigint language sql ${definer ? 'security definer' : ''} as $$ insert into net.http_request_queue(url) values (url) returning id $$;
      create table public.insurance_plans(id uuid primary key, name text); alter table public.insurance_plans enable row level security;
      create table public.insurance_plan_service_rules(id uuid primary key); alter table public.insurance_plan_service_rules enable row level security;
      grant usage on schema net, supabase_functions to anon, authenticated, service_role;
      grant all on all tables in schema net, supabase_functions to anon, authenticated, service_role;
      grant all on all sequences in schema net, supabase_functions to anon, authenticated, service_role;
      grant execute on function net.http_post(text) to anon, authenticated;
      grant all on public.insurance_plans, public.insurance_plan_service_rules to anon, authenticated, service_role;`);
    const can = async (role, t, p) => (await db.query('select has_table_privilege($1, $2, $3) x', [role, t, p])).rows[0].x;
    const canCol = async (role, t, c, p) => (await db.query('select has_column_privilege($1, $2, $3, $4) x', [role, t, c, p])).rows[0].x;
    const snapshot = async () => (await db.query(`select c.oid::regclass::text t, a.grantee::regrole::text g, a.privilege_type p
      from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
      where c.oid in ('net.http_request_queue'::regclass, 'net._http_response'::regclass, 'supabase_functions.hooks'::regclass,
                      'public.insurance_plans'::regclass, 'public.insurance_plan_service_rules'::regclass) order by 1, 2, 3`)).rows;
    const before = await snapshot();
    // a role that neither owns the tables nor is superuser is refused before anything changes (the net grants belong to their owner)
    await db.exec('create role plain_migrator; grant usage, create on schema public to plain_migrator; grant usage on schema net, supabase_functions to plain_migrator');
    await db.exec('set role plain_migrator');
    await assert.rejects(() => db.exec(MIG), /apply this file as that role or a superuser/, 'non-owner refused');
    await db.exec('rollback'); await db.exec('reset role');
    assert.deepEqual(await snapshot(), before, 'refusal changed nothing');
    await db.exec(MIG);
    const after1 = await snapshot();
    await db.exec(MIG);   // idempotent
    assert.deepEqual(await snapshot(), after1, 'second run changes nothing');
    for (const role of ['anon', 'authenticated']) {
      for (const t of ['net.http_request_queue', 'net._http_response', 'supabase_functions.hooks']) {
        for (const p of ['SELECT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER']) assert.equal(await can(role, t, p), false, `${role} ${p} ${t}`);
        assert.equal(await can(role, t, 'INSERT'), true, `${role} keeps INSERT on ${t}`);
      }
      assert.equal(await canCol(role, 'net.http_request_queue', 'id', 'SELECT'), !definer, `${role} SELECT(id) only when http_post is not definer`);
      assert.equal(await canCol(role, 'net.http_request_queue', 'headers', 'SELECT'), false, `${role} never reads the headers`);
      for (const t of ['public.insurance_plans', 'public.insurance_plan_service_rules'])
        for (const p of ['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']) assert.equal(await can(role, t, p), false, `${role} ${p} ${t}`);
    }
    assert.equal(await can('service_role', 'public.insurance_plans', 'SELECT'), true, 'service_role unchanged');
    assert.equal(await can('service_role', 'net.http_request_queue', 'SELECT'), true, 'service_role unchanged on the queue');
    // a signed-in user can still enqueue a request (database triggers that call net.http_post as the user keep working)
    await db.exec('set role authenticated');
    const id = (await db.query("select net.http_post('http://127.0.0.1:9/x') id")).rows[0].id;
    assert.ok(id, 'enqueue as authenticated still works');
    await assert.rejects(() => db.query('select headers from net.http_request_queue'), /permission denied/, 'headers not readable');
    await assert.rejects(() => db.query('select * from public.insurance_plans'), /permission denied/, 'insurance plans not readable');
    await db.exec('reset role');
    // saved grants are internal
    assert.equal(await can('authenticated', 'public.security_grant_saved', 'SELECT'), false, 'saved grants not readable by clients');
    // rollback restores exactly
    await db.exec(fs.readFileSync(R, 'utf8'));
    assert.deepEqual(await snapshot(), before, 'rollback restores every grant');
    assert.equal((await db.query("select to_regclass('public.security_grant_saved') t")).rows[0].t, null, 'saved-grant table gone after rollback');
    await db.close();
  }
  console.log('lock-exposed-queue-grants-sql: ok');
})().catch(e => { console.error(e); process.exit(1); });
