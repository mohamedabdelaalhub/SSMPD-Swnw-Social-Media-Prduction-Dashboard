// ci:fast
// «رسايل فيزيتا» (owner 2026-12-06): mig 20261206100000 on PGlite — the raw SMS table + ingest (service role, idempotent, sizes,
// rate limit), no direct anon / authenticated access, reception list / mark with permissions and the role gate, rollback.
// The edge function supabase/functions/vezeeta-sms-ingest/index.ts runs with Deno / Supabase mocked: secret header, sender filter,
// the app's JSON template, a stable key for a re-sent SMS, no text in the answer.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), mod = require('module');
const { PGlite } = require('@electric-sql/pglite');
const sql = f => fs.readFileSync(path.join(__dirname, '..', 'supabase', f), 'utf8');
const MIG = 'migrations/20261206100000_vezeeta_sms_inbox.sql', RB = 'rollbacks/20261206100000_vezeeta_sms_inbox.rollback.sql';
const SAMPLE = 'رسالة تجريبية: تم حجز كشف مع د. تجربة يوم 2026-12-07 الساعة 6:30 م';
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon nologin; create role authenticated nologin; create role service_role nologin; create schema clinic_reception;
    grant usage on schema public, clinic_reception to anon, authenticated, service_role;
    create table public.admins(id uuid primary key, name text); insert into public.admins values ('00000000-0000-0000-0000-0000000000aa','موظفة استقبال');
    create function public.has_role(r text) returns boolean language sql as $f$ select r = any(string_to_array(coalesce(current_setting('test.roles', true), ''), ',')) $f$;
    create function clinic_reception.access(p_workspace uuid, p_action text) returns uuid language plpgsql as $f$
    begin if current_setting('test.role', true) not in ('reception', 'finance') then raise exception 'ممنوع'; end if;
      if p_action = 'book' and current_setting('test.can_book', true) is distinct from 'yes' then raise exception 'ممنوع'; end if;
      return '00000000-0000-0000-0000-0000000000aa'::uuid; end $f$;`);
  await db.exec(sql(MIG));
  const W = '00000000-0000-0000-0000-000000000001', K = c => c.repeat(64);
  const ing = async (key, sender, body, at) => (await db.query('select public.vezeeta_sms_ingest($1,$2,$3,$4) r', [key, sender, body, at || null])).rows[0].r;
  await db.exec('set role service_role');
  let r = await ing(K('a'), 'Vezeeta', SAMPLE, new Date().toISOString());
  assert.equal(r.ok, true); assert.equal(r.created, true);
  const again = await ing(K('a'), 'Vezeeta', SAMPLE);
  assert.deepEqual([again.ok, again.created, again.id], [true, false, r.id], 'the same SMS twice is stored once');
  assert.equal((await ing('nothex', 'Vezeeta', 'x')).error, 'invalid');
  assert.equal((await ing(K('b'), '', 'x')).error, 'invalid');
  assert.equal((await ing(K('b'), 'Vezeeta', '   ')).error, 'invalid');
  assert.equal((await ing(K('b'), 'Vezeeta', 'x'.repeat(2001))).error, 'too_long');
  const old = await ing(K('c'), 'Vezeeta', 'قديمة', '2020-01-01T00:00:00Z'); assert.equal(old.ok, true);
  await db.exec('reset role');
  assert.equal((await db.query('select sent_at from public.vezeeta_sms where id=$1', [old.id])).rows[0].sent_at, null, 'a silly sent time is dropped');
  // rate limit: 300 an hour
  await db.exec("insert into public.vezeeta_sms(msg_key,sender,body) select lpad(to_hex(g),64,'0'),'Vezeeta','m'||g from generate_series(1000,1297) g");
  await db.exec('set role service_role');
  assert.equal((await ing(K('d'), 'Vezeeta', 'm')).error, 'rate_limited');
  await db.exec('reset role'); await db.exec("delete from public.vezeeta_sms where body like 'm%'");
  for (const role of ['anon', 'authenticated']) {
    await db.exec('set role ' + role);
    await assert.rejects(() => db.query('select * from public.vezeeta_sms'), /permission denied/);
    await assert.rejects(() => db.query("select public.vezeeta_sms_ingest($1,'Vezeeta','x')", [K('e')]), /permission denied/);
    await db.exec('reset role');
  }
  // list / mark
  await db.exec("set role authenticated; set test.role = 'other'; set test.roles = 'designer'");
  await assert.rejects(() => db.query('select public.vezeeta_sms_list($1)', [W]), /ممنوع/);
  await db.exec("set test.role = 'finance'; set test.roles = 'accountant'");
  await assert.rejects(() => db.query('select public.vezeeta_sms_list($1)', [W]), /ليس لديك صلاحية/, 'a finance viewer is refused');
  await db.exec("set test.role = 'reception'; set test.roles = 'reception'");
  let list = (await db.query('select public.vezeeta_sms_list($1) r', [W])).rows[0].r;
  assert.equal(list.length, 2); assert.ok(!('msg_key' in list[0]), 'no key in the list'); assert.equal(list.find(x => x.id === r.id).body, SAMPLE, 'the SMS as it came');
  await assert.rejects(() => db.query("select public.vezeeta_sms_mark($1,$2,'done')", [W, r.id]), /ممنوع/, 'marking needs the book permission');
  await db.exec("set test.can_book = 'yes'");
  assert.equal((await db.query("select public.vezeeta_sms_mark($1,$2,'done') r", [W, r.id])).rows[0].r.status, 'done');
  list = (await db.query("select public.vezeeta_sms_list($1,'done') r", [W])).rows[0].r;
  assert.equal(list.length, 1); assert.equal(list[0].reviewed_by_name, 'موظفة استقبال');
  assert.equal((await db.query("select public.vezeeta_sms_mark($1,$2,'new') r", [W, r.id])).rows[0].r.status, 'new');
  assert.equal((await db.query("select public.vezeeta_sms_list($1,'done') r", [W])).rows[0].r.length, 0, 'back to new');
  await assert.rejects(() => db.query("select public.vezeeta_sms_mark($1,$2,'zzz')", [W, r.id]), /حالة/);
  await assert.rejects(() => db.query("select public.vezeeta_sms_mark($1,gen_random_uuid(),'done')", [W]), /غير موجودة/);
  await db.exec('reset role');
  // the edge function, Deno / Supabase mocked
  const src = fs.readFileSync('supabase/functions/vezeeta-sms-ingest/index.ts', 'utf8').replace(/^import .*$/gm, '');
  const js = mod.stripTypeScriptTypes(src);
  async function fn(env) {
    let handler = null; const calls = [];
    const Deno = { env: { get: k => Object.assign({ VEZEETA_SMS_SECRET: 's3cret', SUPABASE_SERVICE_ROLE_KEY: 'k', SUPABASE_URL: 'http://x' }, env)[k] }, serve: h => { handler = h; } };
    const createClient = () => ({ rpc: async (n, a) => { calls.push([n, a]); await db.exec('set role service_role'); const x = (await db.query('select public.vezeeta_sms_ingest($1,$2,$3,$4) r', [a.p_key, a.p_sender, a.p_body, a.p_sent_at])).rows[0].r; await db.exec('reset role'); return { data: x, error: null }; } });
    new Function('Deno', 'createClient', 'Response', js)(Deno, createClient, Response);
    const post = async (body, secret = 's3cret') => { const res = await handler(new Request('http://x', { method: 'POST', headers: { 'X-Vezeeta-Sms-Secret': secret }, body: typeof body === 'string' ? body : JSON.stringify(body) })); return [res.status, await res.json()]; };
    return { post, calls, handler };
  }
  const f = await fn({});
  assert.equal((await f.post({ from: 'Vezeeta', text: 'x' }, 'wrong'))[0], 401, 'wrong secret');
  assert.equal((await f.handler(new Request('http://x'))).status, 405, 'POST only');
  assert.equal((await f.post('not json'))[0], 400);
  const sms = { from: 'Vezeeta', text: SAMPLE + ' (2)', sentStamp: Date.now(), receivedStamp: Date.now() + 500, sim: 'sim1' };
  let [st, out] = await f.post(sms); assert.equal(st, 200); assert.deepEqual(out, { ok: true, created: true }); assert.ok(!JSON.stringify(out).includes('تجريبية'), 'the text is never echoed');
  [st, out] = await f.post({ ...sms, receivedStamp: Date.now() + 9000 }); assert.deepEqual(out, { ok: true, created: false }, 'the app retrying the same SMS is stored once');
  assert.equal(f.calls[0][1].p_sender, 'Vezeeta'); assert.match(f.calls[0][1].p_key, /^[0-9a-f]{64}$/);
  const g = await fn({ VEZEETA_SMS_SENDERS: 'Vezeeta, VEZEETA-EG' });
  [st, out] = await g.post({ from: 'BankX', text: 'كود التحقق 1234', sentStamp: Date.now() });
  assert.deepEqual(out, { ok: true, skipped: true }, 'another sender is answered ok and stored nowhere'); assert.equal(g.calls.length, 0);
  [st, out] = await g.post({ from: 'vezeeta-eg', text: SAMPLE + ' (3)', sentStamp: String(Math.floor(Date.now() / 1000)) }); assert.equal(out.created, true, 'allowed sender, case-insensitive; seconds stamp');
  assert.equal((await (await fn({ VEZEETA_SMS_SECRET: undefined })).post({ from: 'a', text: 'b' }))[0], 500, 'no secret configured → refused');
  // applying twice is refused; rollback removes everything
  await assert.rejects(() => db.exec(sql(MIG)), /من قبل/); await db.exec('rollback');
  const LIVE = fs.readFileSync('tests/vezeeta-sms-inbox-live-rollback.sql', 'utf8'), M = sql(MIG);
  assert.ok(LIVE.includes(M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('commit;')).trim()), 'the live test carries the migration body'); assert.match(LIVE.trim(), /rollback;$/);
  await db.exec(sql(RB));
  assert.equal((await db.query("select count(*)::int n from pg_proc where proname like 'vezeeta_sms%'")).rows[0].n, 0);
  assert.equal((await db.query("select to_regclass('public.vezeeta_sms') t")).rows[0].t, null);
  await db.close();
  console.log('PASS vezeeta sms inbox: ingest (idempotent, sizes, rate limit), no direct access, reception list / mark with the role gate, edge function (secret, sender filter, app template, retries once, no echo), rollback');
})().catch(e => { console.error(e); process.exit(1); });
