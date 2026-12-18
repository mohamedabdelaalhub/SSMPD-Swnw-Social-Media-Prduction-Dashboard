// ci:fast
// 20261218420000 «إدخال مفتاح سري» — META_APP_SECRET as a second name: applied on top of 20261216600000 on PGlite with a stub Vault.
// Proves: super admin only; META_APP_SECRET must be exactly 32 lowercase hex characters; ANTHROPIC_API_KEY rules unchanged; value lands in
// Vault as 'drop:META_APP_SECRET', the log keeps name + fp + who (never the value); messages never echo the value; second run refused;
// rollback returns to ANTHROPIC_API_KEY only (log rows + drop copy of META_APP_SECRET deleted, the Anthropic row/secret kept);
// the live dry-run body is the migration body and the dry-run itself passes on the stub (every row PASS, nothing kept).
const fs = require('fs'), path = require('path'), crypto = require('crypto'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const ROOT = path.resolve(__dirname, '..'), rd = p => fs.readFileSync(path.join(ROOT, p), 'utf8');
const BASE = rd('supabase/migrations/20261216600000_owner_secret_drop.sql'), MIG = rd('supabase/migrations/20261218420000_owner_secret_drop_meta_app_secret.sql');
const RB = rd('supabase/rollbacks/20261218420000_owner_secret_drop_meta_app_secret.rollback.sql'), LIVE = rd('tests/owner-secret-drop-meta-live-rollback.sql');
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
    grant usage on schema auth to anon, authenticated; grant execute on function auth.uid() to anon, authenticated;
    create table public.admins(id uuid primary key, user_id uuid, role text, active boolean default true, created_at timestamptz default now());
    create table public.admin_extra_roles(admin_id uuid, role text);
    insert into public.admins(id, user_id, role) values ('${SUPER}', '${SUPER_UID}', 'super_admin'), ('${REC}', '${REC_UID}', 'reception');
    create function public.is_super() returns boolean language sql security definer stable set search_path = public as $$
      select exists (select 1 from public.admins where user_id = auth.uid() and active and role = 'super_admin') $$;
    revoke all on function public.is_super() from public; grant execute on function public.is_super() to authenticated;
    create function public.my_admin_id() returns uuid language sql security definer stable set search_path = public as $$ select id from public.admins where user_id = auth.uid() $$;
    grant execute on function public.my_admin_id() to authenticated;
    create table vault.secrets(id uuid primary key default gen_random_uuid(), name text unique, description text, secret text not null);
    create view vault.decrypted_secrets as select id, name, description, secret, secret as decrypted_secret from vault.secrets;
    create function vault.create_secret(new_secret text, new_name text default null, new_description text default '', new_key_id uuid default null) returns uuid language sql as $$
      insert into vault.secrets(name, description, secret) values (new_name, new_description, new_secret) returning id $$;
    create function vault.update_secret(secret_id uuid, new_secret text default null, new_name text default null, new_description text default null, new_key_id uuid default null) returns void language sql as $$
      update vault.secrets set secret = coalesce(new_secret, secret), name = coalesce(new_name, name), description = coalesce(new_description, description) where id = secret_id $$;
    revoke all on schema vault from public;`);
  await db.exec(BASE);
  const fp = v => crypto.createHash('sha256').update(v, 'utf8').digest('hex').slice(0, 8);
  const HEX = 'ab12'.repeat(8), HEX2 = '0f9e'.repeat(8), ANT = 'sk-ant-test-' + 'x'.repeat(90);
  const as = async uid => { await db.exec('reset role');
    await db.query("select set_config('request.jwt.claim.sub', $1, false), set_config('request.jwt.claims', $2, false)", [uid || '', uid ? JSON.stringify({ sub: uid, role: 'authenticated' }) : '']);
    await db.exec(uid ? 'set role authenticated' : 'set role anon'); };
  const drop = (n, v) => db.query('select public.owner_secret_drop($1, $2) r', [n, v]).then(x => x.rows[0].r);
  await as(SUPER_UID);
  await assert.rejects(() => drop('META_APP_SECRET', HEX), /مش في القايمة/, 'before the migration the name is refused');
  await db.exec('reset role');
  // live dry-run on top of the base, nothing kept
  { const res = await db.exec(LIVE), rows = res.filter(x => x.rows && x.rows.length && x.rows[0].result !== undefined).pop().rows;
    assert.deepEqual(rows.filter(r => r.result !== 'PASS'), [], 'live dry-run: every step PASS'); assert.equal(rows.length, 8, '8 steps');
    await assert.rejects(async () => { await as(SUPER_UID); await drop('META_APP_SECRET', HEX); }, /مش في القايمة/, 'dry-run kept nothing'); await db.exec('reset role'); }
  await db.exec(MIG);
  await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/, 'second run refused'); await db.exec('rollback');
  await as(REC_UID);
  await assert.rejects(() => drop('META_APP_SECRET', HEX), e => /للسوبر أدمن بس/.test(e.message) && !e.message.includes(HEX), 'plain refused');
  await as(SUPER_UID);
  const r = await drop('META_APP_SECRET', HEX);
  assert.deepEqual(Object.keys(r).sort(), ['fp', 'name', 'ok', 'stored_at']); assert.equal(r.name, 'META_APP_SECRET'); assert.equal(r.fp, fp(HEX)); assert(!JSON.stringify(r).includes(HEX));
  for (const [v, why] of [[HEX.toUpperCase(), 'uppercase'], [HEX.slice(0, 31), '31'], [HEX + 'a', '33'], [HEX.slice(0, 31) + ' ', 'space'], [HEX.slice(0, 16) + '\n' + HEX.slice(17), 'newline'], [ANT, 'sk-ant'], ['g'.repeat(32), 'non-hex'], [null, 'null']])
    await assert.rejects(() => drop('META_APP_SECRET', v), e => !e.message.includes(HEX.slice(0, 8)) && !e.message.includes('sk-ant-test'), 'refused: ' + why);
  await assert.rejects(() => drop('ANTHROPIC_API_KEY', HEX), /sk-ant-/, 'a hex value is not an Anthropic key');
  const ra = await drop('ANTHROPIC_API_KEY', ANT); assert.equal(ra.fp, fp(ANT));
  const r2 = await drop('META_APP_SECRET', HEX2); assert.equal(r2.fp, fp(HEX2));
  await db.exec('reset role');
  const v = (await db.query("select count(*)::int n, max(decrypted_secret) s from vault.decrypted_secrets where name = 'drop:META_APP_SECRET'")).rows[0];
  assert.equal(v.n, 1); assert.equal(v.s, HEX2, 'replaced');
  assert.deepEqual((await db.query('select name, fp from public.owner_secret_drops order by id')).rows, [{ name: 'META_APP_SECRET', fp: fp(HEX) }, { name: 'ANTHROPIC_API_KEY', fp: fp(ANT) }, { name: 'META_APP_SECRET', fp: fp(HEX2) }]);
  await as(SUPER_UID);
  await assert.rejects(() => db.query('select * from vault.decrypted_secrets'), /permission denied/); await assert.rejects(() => db.query('select * from public.owner_secret_drops'), /permission denied/);
  await db.exec('reset role');
  await db.exec(RB);
  assert.deepEqual((await db.query('select name from public.owner_secret_drops order by id')).rows, [{ name: 'ANTHROPIC_API_KEY' }], 'only the Anthropic log row kept');
  assert.equal((await db.query("select count(*)::int n from vault.secrets where name = 'drop:META_APP_SECRET'")).rows[0].n, 0);
  assert.equal((await db.query("select count(*)::int n from vault.secrets where name = 'drop:ANTHROPIC_API_KEY'")).rows[0].n, 1, 'Anthropic drop copy untouched');
  await as(SUPER_UID); await assert.rejects(() => drop('META_APP_SECRET', HEX), /مش في القايمة/, 'name refused again'); assert.equal((await drop('ANTHROPIC_API_KEY', ANT)).fp, fp(ANT), 'Anthropic still works'); await db.exec('reset role');
  await db.close();
  console.log('owner-secret-drop-meta-sql: ok');
})().catch(e => { console.error(e); process.exit(1); });
