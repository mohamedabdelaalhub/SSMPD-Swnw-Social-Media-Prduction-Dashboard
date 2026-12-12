// ci:fast
// «فيزيتا + اكشف + كلينيدو» (owner 2026-12-06; mig 20261206450000) on PGlite + the real edge function vezeeta-sms-ingest (mocked Deno):
//  - the 5-argument ingest stores source vezeeta / akshef / clinidu; a bad source is refused; the 4-argument one still works (vezeeta);
//  - vezeeta_sms_list returns 'source'; the function takes ?src= (and "source" in the body), clinido → clinidu, a bad src → 400;
//  - the same SMS re-sent is stored once; rollback puts the list back (no 'source') and drops the column.
// The reception card shows the platform: assets/js/reception/reception-vezeeta-sms.js «حجز جديد من اكشف — راجعه» / mixed counts.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), mod = require('module'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const { PGlite } = require('@electric-sql/pglite');
const sql = f => fs.readFileSync(path.join(__dirname, '..', 'supabase', f), 'utf8');
const MIG1 = 'migrations/20261206100000_vezeeta_sms_inbox.sql', MIG = 'migrations/20261206450000_booking_sms_sources.sql', RB = 'rollbacks/20261206450000_booking_sms_sources.rollback.sql';
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon nologin; create role authenticated nologin; create role service_role nologin; create schema clinic_reception;
    grant usage on schema public, clinic_reception to anon, authenticated, service_role;
    create table public.admins(id uuid primary key, name text);
    create function public.has_role(r text) returns boolean language sql as $f$ select r = any(string_to_array(coalesce(current_setting('test.roles', true), ''), ',')) $f$;
    create function clinic_reception.access(p_workspace uuid, p_action text) returns uuid language plpgsql as $f$ begin return '00000000-0000-0000-0000-0000000000aa'::uuid; end $f$;`);
  await db.exec(sql(MIG1));
  const listBefore = (await db.query("select pg_get_functiondef('public.vezeeta_sms_list(uuid,text,integer)'::regprocedure) d")).rows[0].d;
  await db.exec(sql(MIG));
  await assert.rejects(() => db.exec(sql(MIG)), /من قبل/); await db.exec('rollback');
  const K = c => c.repeat(64), W = '00000000-0000-0000-0000-000000000001';
  await db.exec('set role service_role');
  const ing5 = async (k, src) => (await db.query('select public.vezeeta_sms_ingest($1,$2,$3,$4,$5) r', [k, 'Sender', 'نص تجريبي ' + k.slice(0, 2), null, src])).rows[0].r;
  assert.equal((await ing5(K('a'), 'akshef')).source, 'akshef');
  assert.equal((await ing5(K('b'), 'clinidu')).ok, true);
  assert.equal((await ing5(K('c'), null)).source, 'vezeeta', 'no source = vezeeta');
  assert.equal((await ing5(K('d'), 'facebook')).error, 'invalid_source');
  assert.equal((await db.query("select public.vezeeta_sms_ingest($1,'Vezeeta','قديم',null) r", [K('e')])).rows[0].r.ok, true, 'the 4-argument ingest still works');
  await db.exec('reset role');
  await db.exec("set role authenticated; set test.roles = 'reception'");
  const list = (await db.query('select public.vezeeta_sms_list($1) r', [W])).rows[0].r;
  await db.exec('reset role');
  const bySrc = Object.fromEntries(list.map(r => [r.body, r.source]));
  assert.equal(bySrc['نص تجريبي aa'], 'akshef'); assert.equal(bySrc['نص تجريبي bb'], 'clinidu'); assert.equal(bySrc['نص تجريبي cc'], 'vezeeta'); assert.equal(bySrc['قديم'], 'vezeeta');
  // the edge function
  const src = fs.readFileSync('supabase/functions/vezeeta-sms-ingest/index.ts', 'utf8').replace(/^import .*$/gm, '');
  let handler = null;
  const Deno = { env: { get: k => ({ VEZEETA_SMS_SECRET: 's3cret', SUPABASE_SERVICE_ROLE_KEY: 'k', SUPABASE_URL: 'http://x' })[k] }, serve: h => { handler = h; } };
  const createClient = () => ({ rpc: async (n, a) => { await db.exec('set role service_role'); const x = (await db.query('select public.vezeeta_sms_ingest($1,$2,$3,$4,$5) r', [a.p_key, a.p_sender, a.p_body, a.p_sent_at, a.p_source])).rows[0].r; await db.exec('reset role'); return { data: x, error: null }; } });
  new Function('Deno', 'createClient', 'Response', mod.stripTypeScriptTypes(src))(Deno, createClient, Response);
  const post = async (q, body) => { const r = await handler(new Request('http://x/functions/v1/vezeeta-sms-ingest' + q, { method: 'POST', headers: { 'X-Vezeeta-Sms-Secret': 's3cret' }, body: JSON.stringify(body) })); return [r.status, await r.json()]; };
  const now = Date.now();
  let [st, out] = await post('?src=akshef', { from: 'Akshef', text: 'رسالة اكشف تجريبية', sentStamp: now }); assert.deepEqual([st, out.created], [200, true]);
  [st, out] = await post('?src=clinido', { from: 'Clinido', text: 'رسالة كلينيدو تجريبية', sentStamp: now }); assert.equal(st, 200);
  [st, out] = await post('', { from: 'Clinido', text: 'رسالة بالـbody', source: 'clinidu', sentStamp: now }); assert.equal(st, 200);
  [st, out] = await post('?src=constructor', { from: 'X', text: 'y' }); assert.deepEqual([st, out.error], [400, 'invalid_source']);
  [st, out] = await post('?src=akshef', { from: 'Akshef', text: 'رسالة اكشف تجريبية', sentStamp: now }); assert.equal(out.created, false, 're-sent once');
  const rows = (await db.query("select body, source from public.vezeeta_sms where body like 'رسالة%' order by body")).rows;
  assert.deepEqual(rows.map(r => r.source).sort(), ['akshef', 'clinidu', 'clinidu']);
  // the reception card
  const dom = new JSDOM('<div class="rx-shell"><header class="rx-header">x</header></div>', { url: 'https://t.invalid', runScripts: 'outside-only' }), w = dom.window;
  let data = [{ id: '1', source: 'akshef', sender: 'A', body: 'x', received_at: new Date().toISOString(), status: 'new' }];
  w.SSMPDDb = { client: { rpc: () => Promise.resolve({ data }) } }; w.SSMPDAuth = { currentAdmin: { role: 'reception' } }; w.SSMPDRoles = { hasAnyRole: (a, l) => l.includes(a.role) };
  w.eval(fs.readFileSync('assets/js/reception/reception-vezeeta-sms.js', 'utf8'));
  w.SSMPDVezeetaSms.decorate({ data: { workspace: { mode: 'live' } }, workspace: 'ws', host: w.document.body }); await new Promise(r => setTimeout(r, 50));
  const box = w.document.getElementById('vezeeta-sms-rx'); assert.match(box.textContent, /حجز جديد من اكشف — راجعه/);
  data = data.concat([{ id: '2', source: 'clinidu', sender: 'C', body: 'y', received_at: new Date().toISOString(), status: 'new' }, { id: '3', sender: 'V', body: 'z', received_at: new Date().toISOString(), status: 'new' }]);
  await w.SSMPDVezeetaSms.refresh(box); assert.match(box.textContent, /حجز جديد \(اكشف 1 · كلينيدو 1 · فيزيتا 1\) — راجعه/);
  box.querySelector('[data-vz-open]').click(); await new Promise(r => setTimeout(r, 30));
  assert.deepEqual([...box.querySelectorAll('.vz-item .vz-src')].map(x => x.textContent).sort(), ['اكشف', 'فيزيتا', 'كلينيدو']);
  box.querySelector('[data-vz-id="1"]').click(); assert.equal(box.querySelector('.vz-pop h3').textContent, 'رسالة اكشف');
  box.querySelector('[data-vz-close]').click(); assert.equal(box.querySelector('.vz-pop'), null, '✕');
  // the live test + rollback
  const LIVE = fs.readFileSync('tests/booking-sms-sources-live-rollback.sql', 'utf8'), M = sql(MIG);
  assert.ok(LIVE.includes(M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('commit;')).trim())); assert.match(LIVE.trim(), /rollback;$/);
  await db.exec(sql(RB));
  assert.equal((await db.query("select count(*)::int n from information_schema.columns where table_name='vezeeta_sms' and column_name='source'")).rows[0].n, 0);
  assert.equal((await db.query("select pg_get_functiondef('public.vezeeta_sms_list(uuid,text,integer)'::regprocedure) d")).rows[0].d, listBefore, 'the list is back exactly');
  assert.equal((await db.query("select to_regprocedure('public.vezeeta_sms_ingest(text,text,text,timestamptz,text)') f")).rows[0].f, null);
  console.log('PASS booking sms sources: vezeeta / akshef / clinidu stored (5-arg ingest, ?src= and body "source", clinido → clinidu, bad → 400), list returns source, card «حجز جديد من اكشف» / mixed counts / chips / «رسالة اكشف» + ✕; rollback exact.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
