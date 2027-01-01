// ci:fast
// 20261216600000 «إدخال مفتاح سري»: public.owner_secret_drop on PGlite with a stub Supabase Vault (same function names / view as live).
// Proves: only a super admin stores (a plain account and anon refused); the format rules (sk-ant-, 80–200, no whitespace) and the name list;
// the value lands in Vault as 'drop:ANTHROPIC_API_KEY' and a second drop replaces it; the answer is {ok, name, fp, stored_at} with the
// 8-character SHA-256 prefix; the log keeps name + fp + who + when, never the value; error messages never contain the value; clients
// cannot read Vault or the log; second run refused; rollback removes everything incl. the drop copy; the live dry-run body is the migration
// body and the live dry-run itself passes on this stub (every row PASS, nothing kept).
const fs = require('fs'), path = require('path'), crypto = require('crypto'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const ROOT = path.resolve(__dirname, '..');
const MIG = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261216600000_owner_secret_drop.sql'), 'utf8');
const RB = fs.readFileSync(path.join(ROOT, 'supabase/rollbacks/20261216600000_owner_secret_drop.rollback.sql'), 'utf8');
const LIVE = fs.readFileSync(path.join(__dirname, 'owner-secret-drop-live-rollback.sql'), 'utf8');
{ const i = LIVE.indexOf('<<<\n', LIVE.indexOf('-- >>> BEGIN migration body')) + 4, j = LIVE.indexOf('\n-- >>> END migration body <<<');
  assert(i > 3 && j > i, 'live markers');
  assert.equal(LIVE.slice(i, j), MIG.split('\n').filter(l => l !== 'begin;' && l !== 'commit;').join('\n').replace(/\n+$/, ''), 'live body = migration');
  assert.match(LIVE, /\nrollback;\s*$/, 'live test ends in rollback'); }
const SUPER = '00000000-0000-4000-8000-000000000001', REC = '00000000-0000-4000-8000-000000000002';
const SUPER_UID = '00000000-0000-4000-8000-0000000000a1', REC_UID = '00000000-0000-4000-8000-0000000000a2';
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create role service_role;
    create schema auth; create schema vault;
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    grant usage on schema auth to anon, authenticated;
    grant execute on function auth.uid() to anon, authenticated;
    create table public.admins(id uuid primary key, user_id uuid, role text, active boolean default true, created_at timestamptz default now());
    create table public.admin_extra_roles(admin_id uuid, role text);
    insert into public.admins(id, user_id, role) values ('${SUPER}', '${SUPER_UID}', 'super_admin'), ('${REC}', '${REC_UID}', 'reception');
    create function public.is_super() returns boolean language sql security definer stable set search_path = public as $$
      select exists (select 1 from public.admins where user_id = auth.uid() and active and role = 'super_admin') $$;
    revoke all on function public.is_super() from public; grant execute on function public.is_super() to authenticated;
    create function public.my_admin_id() returns uuid language sql security definer stable set search_path = public as $$
      select id from public.admins where user_id = auth.uid() $$;
    grant execute on function public.my_admin_id() to authenticated;
    -- stub Vault, same names as Supabase Vault (no client grants, like live)
    create table vault.secrets(id uuid primary key default gen_random_uuid(), name text unique, description text, secret text not null);
    create view vault.decrypted_secrets as select id, name, description, secret, secret as decrypted_secret from vault.secrets;
    -- the supabase_vault 0.3.x signatures (as on live)
    create function vault.create_secret(new_secret text, new_name text default null, new_description text default '', new_key_id uuid default null) returns uuid language sql as $$
      insert into vault.secrets(name, description, secret) values (new_name, new_description, new_secret) returning id $$;
    create function vault.update_secret(secret_id uuid, new_secret text default null, new_name text default null, new_description text default null, new_key_id uuid default null) returns void language sql as $$
      update vault.secrets set secret = coalesce(new_secret, secret), name = coalesce(new_name, name), description = coalesce(new_description, description) where id = secret_id $$;
    revoke all on schema vault from public;`);
  const fake = 'sk-ant-test-' + 'x'.repeat(90), fp = v => crypto.createHash('sha256').update(v, 'utf8').digest('hex').slice(0, 8);
  const as = async uid => { await db.exec('reset role');
    await db.query("select set_config('request.jwt.claim.sub', $1, false), set_config('request.jwt.claims', $2, false)", [uid || '', uid ? JSON.stringify({ sub: uid, role: 'authenticated' }) : '']);
    await db.exec(uid ? 'set role authenticated' : 'set role anon'); };
  const drop = (n, v) => db.query('select public.owner_secret_drop($1, $2) r', [n, v]).then(x => x.rows[0].r);
  // the live dry-run on this stub: every step PASS, nothing kept
  { const res = await db.exec(LIVE), rows = res.filter(x => x.rows && x.rows.length && x.rows[0].result !== undefined).pop().rows;
    assert.deepEqual(rows.filter(r => r.result !== 'PASS'), [], 'live dry-run: every step PASS');
    assert.equal(rows.length, 10, 'live dry-run: 10 steps');
    assert.equal((await db.query("select to_regprocedure('public.owner_secret_drop(text,text)') p")).rows[0].p, null, 'live dry-run kept nothing'); }
  await db.exec(MIG);
  await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/, 'second run refused'); await db.exec('rollback');
  // plain account + anon refused; value never in the message
  await as(REC_UID);
  await assert.rejects(() => drop('ANTHROPIC_API_KEY', fake), e => /للسوبر أدمن بس/.test(e.message) && !e.message.includes('sk-ant'), 'plain refused');
  await db.exec('reset role'); await db.exec('set role anon');
  await assert.rejects(() => drop('ANTHROPIC_API_KEY', fake), /permission denied/, 'anon cannot execute');
  // super: stores, answers only {ok, name, fp, stored_at}
  await as(SUPER_UID);
  const r = await drop('ANTHROPIC_API_KEY', fake);
  assert.deepEqual(Object.keys(r).sort(), ['fp', 'name', 'ok', 'stored_at']);
  assert.equal(r.ok, true); assert.equal(r.name, 'ANTHROPIC_API_KEY'); assert.equal(r.fp, fp(fake));
  assert(!JSON.stringify(r).includes('sk-ant'), 'answer has no value');
  // format + name rules; messages never echo the value
  for (const [n, v, why] of [['ANTHROPIC_API_KEY', 'sk-xyz-' + 'x'.repeat(90), 'prefix'], ['ANTHROPIC_API_KEY', 'sk-ant-short', 'short'],
    ['ANTHROPIC_API_KEY', 'sk-ant-' + 'x'.repeat(200), 'long'], ['ANTHROPIC_API_KEY', 'sk-ant-test ' + 'x'.repeat(90), 'space'],
    ['ANTHROPIC_API_KEY', 'sk-ant-test\n' + 'x'.repeat(90), 'newline'], ['OPENAI_API_KEY', fake, 'name'], ['', fake, 'empty name'], ['ANTHROPIC_API_KEY', null, 'null']])
    await assert.rejects(() => drop(n, v), e => !e.message.includes('xxxxxxxx') && !e.message.includes('sk-ant-test'), 'refused: ' + why);
  // clients read nothing
  await assert.rejects(() => db.query('select * from vault.decrypted_secrets'), /permission denied/, 'authenticated cannot read Vault');
  await assert.rejects(() => db.query('select * from public.owner_secret_drops'), /permission denied/, 'authenticated cannot read the log');
  // second drop replaces the same Vault secret
  const fake2 = 'sk-ant-test-' + 'y'.repeat(120), r2 = await drop('ANTHROPIC_API_KEY', fake2);
  assert.equal(r2.fp, fp(fake2));
  await db.exec('reset role');
  const v = (await db.query("select count(*)::int n, max(decrypted_secret) s from vault.decrypted_secrets where name = 'drop:ANTHROPIC_API_KEY'")).rows[0];
  assert.equal(v.n, 1, 'one Vault secret'); assert.equal(v.s, fake2, 'replaced with the new value');
  const log = (await db.query('select name, fp, dropped_by::text who from public.owner_secret_drops order by id')).rows;
  assert.deepEqual(log, [{ name: 'ANTHROPIC_API_KEY', fp: fp(fake), who: SUPER }, { name: 'ANTHROPIC_API_KEY', fp: fp(fake2), who: SUPER }], 'log: name + fp + who');
  assert.deepEqual((await db.query("select column_name c from information_schema.columns where table_schema = 'public' and table_name = 'owner_secret_drops' order by ordinal_position")).rows.map(x => x.c),
    ['id', 'name', 'fp', 'dropped_by', 'dropped_at'], 'no value column');
  // rollback removes the function, the log and the drop copy
  await db.exec(RB);
  assert.equal((await db.query("select to_regprocedure('public.owner_secret_drop(text,text)') p")).rows[0].p, null);
  assert.equal((await db.query("select to_regclass('public.owner_secret_drops') t")).rows[0].t, null);
  assert.equal((await db.query("select count(*)::int n from vault.secrets where name = 'drop:ANTHROPIC_API_KEY'")).rows[0].n, 0, 'drop copy deleted');
  await db.close();
  console.log('owner-secret-drop-sql: ok');
})().catch(e => { console.error(e); process.exit(1); });
