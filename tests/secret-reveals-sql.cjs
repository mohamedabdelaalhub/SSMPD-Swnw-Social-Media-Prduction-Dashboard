// ci:fast
// «كارت مفتاح فيزيتا» (owner 2026-12-06): mig 20261206240000 on PGlite + the real edge function supabase/functions/vezeeta-sms-key
// with Deno / Supabase mocked.
//  - secret_reveal_log: active super admin (base role) → logged + a 🔔 notice to EVERY active super admin; 3 per 24 h then 'limit';
//    a super admin only by an extra role / an inactive super / a reception account → 'forbidden'; service role only; RLS read for supers;
//  - the function: no login → 401; reception → 403; super → the Headers line with the key + the webhook URL; the 4th → 429;
//    no key configured → 500; the key never goes into the database; rollback removes everything.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), mod = require('module');
const { PGlite } = require('@electric-sql/pglite');
const sql = f => fs.readFileSync(path.join(__dirname, '..', 'supabase', f), 'utf8');
const MIG = 'migrations/20261206240000_secret_reveals.sql', RB = 'rollbacks/20261206240000_secret_reveals.rollback.sql';
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon nologin; create role authenticated nologin; create role service_role nologin; grant usage on schema public to anon, authenticated, service_role;
    create table public.admins(id uuid primary key, user_id uuid, name text, role text, active boolean);
    insert into public.admins values ('${U(1)}','${U(101)}','المالك','super_admin',true),('${U(2)}','${U(102)}','سوبر تاني','super_admin',true),
      ('${U(3)}','${U(103)}','سوبر موقوف','super_admin',false),('${U(4)}','${U(104)}','موظفة استقبال','reception',true);
    create function public.my_admin_id() returns uuid language sql stable as $f$ select nullif(current_setting('test.admin', true), '')::uuid $f$;
    create function public.has_role(r text) returns boolean language sql stable security definer as $f$ select exists(select 1 from public.admins where id = public.my_admin_id() and role = r and active) $f$;
    create table public.task_notifications(id uuid primary key default gen_random_uuid(), recipient_id uuid not null, task_id uuid, kind text not null, message text not null,
      reference_date date not null default current_date, created_at timestamptz default now(), read_at timestamptz);`);
  await db.exec(sql(MIG));
  const log = async (a, k = 'VEZEETA_SMS_SECRET') => { await db.exec('set role service_role'); const r = (await db.query('select public.secret_reveal_log($1,$2,$3,$4) r', [a, k, 'Mozilla/5.0 test', 'a'.repeat(64)])).rows[0].r; await db.exec('reset role'); return r; };
  let r = await log(U(1)); assert.equal(r.ok, true); assert.equal(r.left, 2);
  const notes = (await db.query('select recipient_id, message from public.task_notifications order by recipient_id')).rows;
  assert.deepEqual(notes.map(n => n.recipient_id), [U(1), U(2)], 'every ACTIVE super admin gets a notice');
  assert.match(notes[0].message, /^اتعرض مفتاح موبايل فيزيتا — المالك — \d{4}-\d\d-\d\d \d\d:\d\d$/);
  assert.equal((await log(U(1))).left, 1); assert.equal((await log(U(1))).left, 0);
  r = await log(U(1)); assert.deepEqual([r.ok, r.error], [false, 'limit'], '3 a day');
  assert.equal((await log(U(2))).ok, true, 'the limit is per admin');
  for (const who of [U(3), U(4), U(99)]) assert.equal((await log(who)).error, 'forbidden');
  assert.equal((await log(U(1), 'bad key')).error, 'invalid');
  for (const role of ['anon', 'authenticated']) {
    await db.exec('set role ' + role);
    await assert.rejects(() => db.query("select public.secret_reveal_log($1,'VEZEETA_SMS_SECRET')", [U(1)]), /permission denied/);
    await db.exec('reset role');
  }
  const seen = async a => { await db.query("select set_config('test.admin',$1,false)", [a]); await db.exec('set role authenticated'); const n = (await db.query('select count(*)::int n from public.secret_reveals')).rows[0].n; await db.exec('reset role'); return n; };
  assert.equal(await seen(U(1)), 4); assert.equal(await seen(U(4)), 0, 'reception reads nothing');
  await db.exec('set role authenticated'); await assert.rejects(() => db.query("insert into public.secret_reveals(admin_id,key_name) values ($1,'X_KEY')", [U(4)]), /permission denied/); await db.exec('reset role');
  // the edge function
  const src = fs.readFileSync('supabase/functions/vezeeta-sms-key/index.ts', 'utf8').replace(/^import .*$/gm, '');
  const js = mod.stripTypeScriptTypes(src);
  async function fn(env) {
    let handler = null;
    const Deno = { env: { get: k => Object.assign({ SUPABASE_URL: 'http://x', SUPABASE_ANON_KEY: 'anon', SUPABASE_SERVICE_ROLE_KEY: 'svc', VEZEETA_SMS_SECRET: 'k'.repeat(48) }, env)[k] }, serve: h => { handler = h; } };
    const createClient = (url, key, opt) => {
      const tok = opt && opt.global && opt.global.headers && opt.global.headers.Authorization;
      return {
        auth: { getUser: async () => { const m = /^Bearer u(\d+)$/.exec(tok || ''); return m ? { data: { user: { id: U(100 + Number(m[1])) } }, error: null } : { data: { user: null }, error: { message: 'bad jwt' } }; } },
        from: () => { let uid = null; const q = { select() { return q; }, eq(c, v) { if (c === 'user_id') uid = v; return q; }, async maybeSingle() { const row = (await db.query('select id, role, active from public.admins where user_id=$1', [uid])).rows[0]; return { data: row || null, error: null }; } }; return q; },
        rpc: async (n, a) => { assert.equal(n, 'secret_reveal_log'); assert.ok(!JSON.stringify(a).includes('kkkk'), 'the key never goes to the database'); await db.exec('set role service_role'); const x = (await db.query('select public.secret_reveal_log($1,$2,$3,$4) r', [a.p_admin, a.p_key, a.p_user_agent, a.p_ip_hash])).rows[0].r; await db.exec('reset role'); return { data: x, error: null }; } };
    };
    new Function('Deno', 'createClient', 'Response', js)(Deno, createClient, Response);
    return async (auth) => { const res = await handler(new Request('http://x', { method: 'POST', headers: Object.assign({ 'x-forwarded-for': '10.0.0.1, 1.1.1.1' }, auth ? { Authorization: auth } : {}) })); return [res.status, await res.json(), res.headers.get('cache-control')]; };
  }
  await db.exec('delete from public.secret_reveals');
  const call = await fn({});
  assert.equal((await call(null))[0], 401, 'no login');
  assert.equal((await call('Bearer nope'))[0], 401, 'bad token');
  let [st, out, cc] = await call('Bearer u4'); assert.equal(st, 403, 'reception refused'); assert.match(out.error, /للسوبر أدمن بس/);
  assert.equal((await call('Bearer u3'))[0], 403, 'inactive super refused');
  [st, out, cc] = await call('Bearer u1');
  assert.equal(st, 200); assert.equal(cc, 'no-store');
  assert.deepEqual(JSON.parse(out.headers_line), { 'X-Vezeeta-Sms-Secret': 'k'.repeat(48) });
  assert.equal(out.webhook_url, 'https://api.swnwclinics.com/functions/v1/vezeeta-sms-ingest'); assert.equal(out.seconds, 60); assert.equal(out.left_today, 2);
  await call('Bearer u1'); await call('Bearer u1');
  [st, out] = await call('Bearer u1'); assert.equal(st, 429); assert.match(out.error, /3 مرات/);
  assert.equal((await (await fn({ VEZEETA_SMS_SECRET: undefined }))('Bearer u2'))[0], 500, 'no key configured');
  const rows = (await db.query('select * from public.secret_reveals')).rows; assert.equal(rows.length, 3); assert.ok(!JSON.stringify(rows).includes('kkkk')); assert.match(rows[0].ip_hash, /^[0-9a-f]{64}$/);
  // apply twice refused; the live test carries the body; rollback
  await assert.rejects(() => db.exec(sql(MIG)), /من قبل/); await db.exec('rollback');
  const LIVE = fs.readFileSync('tests/secret-reveals-live-rollback.sql', 'utf8'), M = sql(MIG);
  assert.ok(LIVE.includes(M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('commit;')).trim()), 'the live test carries the migration body'); assert.match(LIVE.trim(), /rollback;$/);
  await db.exec(sql(RB));
  assert.equal((await db.query("select to_regclass('public.secret_reveals') t")).rows[0].t, null);
  assert.equal((await db.query("select count(*)::int n from pg_proc where proname='secret_reveal_log'")).rows[0].n, 0);
  await db.close();
  console.log('PASS secret reveals: super admin only (base role, active), 3 a day, notice to every active super, service role only, RLS; edge function 401 / 403 / 200 (Headers line + URL, no-store) / 429 / 500, key never in the DB; rollback.');
})().catch(e => { console.error(e); process.exit(1); });
