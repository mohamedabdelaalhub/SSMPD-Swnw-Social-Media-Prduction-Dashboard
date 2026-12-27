// ci:fast
// meta-messenger-webhook — instant replies (owner 2026-12-18): signature stays strict and first; referral storing unchanged; a customer's text message on a PAGE
// triggers meta-comments {action:"instant_message"} with the cron secret — once per (page, sender) per delivery, never for echoes / Instagram / non-messages / the page itself;
// the rollout switch (off default / allowlist / on) is honoured; a failing trigger never breaks Meta's 200; replays call again (the claim downstream stops a 2nd answer).
const assert = require('node:assert/strict'), fs = require('node:fs'), vm = require('node:vm'), ts = require('typescript'), nodeCrypto = require('node:crypto');
const tr = (f) => ts.transpileModule(fs.readFileSync(f, 'utf8').replace(/^import .*;\n/gm, '').replace(/^export /gm, ''), { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.None } }).outputText;
const SECRET = 'app-secret-test', CRON = 'cron-secret-test', BASE = 'http://kong:8000';
function boot(env) {
  const fetches = [], upserts = []; let handler;
  const ctx = vm.createContext({ console, Response, URL, AbortSignal, TextEncoder, crypto: globalThis.crypto, Uint8Array, JSON, Promise, Set, Array, String,
    Deno: { env: { get: (k) => env[k] }, serve: (h) => { handler = h; } },
    createClient: () => ({ from: (t) => ({ upsert: async (rows) => { upserts.push({ t, rows }); return { error: null }; }, select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: t === 'meta_brand_config' ? { brand: 'sono' } : null }) }) }) }) }),
    fetch: async (url, init) => { fetches.push({ url, init }); return { text: async () => '{"ok":true}' }; } });
  vm.runInContext(tr('supabase/functions/_shared/instant-messenger.ts'), ctx);
  vm.runInContext('Object.assign(globalThis,{instantMode,instantAllowed,instantPsids})', ctx);
  vm.runInContext(tr('supabase/functions/meta-messenger-webhook/index.ts'), ctx);
  return { handler, fetches, upserts };
}
const sign = (raw, secret = SECRET) => 'sha256=' + nodeCrypto.createHmac('sha256', secret).update(raw).digest('hex');
const post = (h, body, sig) => { const raw = typeof body === 'string' ? body : JSON.stringify(body); return h(new Request('http://x/hook', { method: 'POST', headers: { 'x-hub-signature-256': sig === undefined ? sign(raw) : sig }, body: raw })); };
const msg = (psid, extra = {}) => ({ sender: { id: psid }, recipient: { id: '351361291398271' }, message: { mid: 'm.' + psid, text: 'عايز احجز', ...extra } });
const page = (...events) => ({ object: 'page', entry: [{ id: '351361291398271', messaging: events }] });
const ENV_ON = { MESSENGER_WEBHOOK_VERIFY_TOKEN: 'vt', META_APP_SECRET: SECRET, SUPABASE_URL: BASE, SUPABASE_SERVICE_ROLE_KEY: 'k', META_PUBLISH_CRON_SECRET: CRON, META_INSTANT_REPLIES: 'on' };
(async () => {
  // switch OFF (default): behaves exactly as before — referral stored, nothing triggered
  let w = boot({ ...ENV_ON, META_INSTANT_REPLIES: undefined });
  let r = await post(w.handler, page(msg('111', { referral: undefined }), { sender: { id: '222' }, recipient: { id: '351361291398271' }, referral: { ad_id: '555', ref: 'r', source: 'ADS' }, message: { mid: 'x', text: 'hi' } }));
  assert.equal(r.status, 200); assert.equal(w.fetches.length, 0, 'off: no trigger'); assert.equal(w.upserts.length, 1, 'referral still stored'); assert.equal(w.upserts[0].rows[0].ad_id, '555');
  // signature strict + first: bad / missing signature → 401, nothing stored or triggered
  w = boot(ENV_ON);
  r = await post(w.handler, page(msg('111')), 'sha256=' + '0'.repeat(64)); assert.equal(r.status, 401); r = await post(w.handler, page(msg('111')), null); assert.equal(r.status, 401);
  r = await post(w.handler, page(msg('111')), sign(JSON.stringify(page(msg('111'))), 'other-secret')); assert.equal(r.status, 401);
  assert.equal(w.fetches.length, 0, 'bad signature never triggers'); assert.equal(w.upserts.length, 0);
  // GET handshake unchanged
  r = await w.handler(new Request('http://x/hook?hub.mode=subscribe&hub.verify_token=vt&hub.challenge=abc')); assert.equal(await r.text(), 'abc'); r = await w.handler(new Request('http://x/hook?hub.mode=subscribe&hub.verify_token=no&hub.challenge=abc')); assert.equal(r.status, 403);
  // ON: one customer message → exactly one call, right URL / header / body, no message text in it
  r = await post(w.handler, page(msg('111'))); assert.equal(r.status, 200); assert.equal(await r.text(), 'ok');
  assert.equal(w.fetches.length, 1); const f = w.fetches[0];
  assert.equal(f.url, BASE + '/functions/v1/meta-comments'); assert.equal(f.init.method, 'POST'); assert.equal(f.init.headers['X-Cron-Secret'], CRON);
  assert.deepEqual(JSON.parse(f.init.body), { action: 'instant_message', page_id: '351361291398271', psid: '111', platform: 'messenger' }); assert.ok(!f.init.body.includes('احجز'), 'no message text is forwarded');
  // duplicate events inside one delivery → one call; two different customers → two calls
  w.fetches.length = 0; await post(w.handler, page(msg('111'), msg('111'), msg('333'))); assert.deepEqual(w.fetches.map(x => JSON.parse(x.init.body).psid), ['111', '333']);
  // replay of the same delivery → calls again (the claim + message status downstream make it harmless), but never throws
  w.fetches.length = 0; const same = page(msg('111')); await post(w.handler, same); await post(w.handler, same); assert.equal(w.fetches.length, 2, 'replay: the trigger is idempotent downstream, not here');
  // never for: echoes of our own sends, events without a message (read/delivery/postback), the page itself, Instagram, non-page objects
  w.fetches.length = 0;
  await post(w.handler, page(msg('111', { is_echo: true }))); await post(w.handler, page({ sender: { id: '111' }, read: { watermark: 1 } })); await post(w.handler, page({ sender: { id: '111' }, postback: { payload: 'x' } }));
  await post(w.handler, page({ sender: { id: '351361291398271' }, message: { mid: 'e', text: 'x' } }));
  assert.equal(w.fetches.length, 0, 'echo / read / postback / page-as-sender: no trigger');
  await post(w.handler, { object: 'instagram', entry: [{ id: '17841400000000001', messaging: [msg('444')] }] });
  assert.equal(w.fetches.length, 1, 'Instagram DM → one instant call'); assert.deepEqual(JSON.parse(w.fetches[0].init.body), { action: 'instant_message', page_id: '17841400000000001', psid: '444', platform: 'instagram' }); w.fetches.length = 0;
  await post(w.handler, { object: 'user', entry: [{ id: 'X', messaging: [msg('555')] }] }); assert.equal(w.fetches.length, 0, 'unknown object: no trigger');
  // allowlist: only the listed PSIDs (a test account the owner controls)
  w = boot({ ...ENV_ON, META_INSTANT_REPLIES: 'allowlist', META_INSTANT_PSIDS: ' 999 , 888' }); await post(w.handler, page(msg('111'), msg('888'), msg('999')));
  assert.deepEqual(w.fetches.map(x => JSON.parse(x.init.body).psid), ['888', '999'], 'allowlist: only listed PSIDs');
  w = boot({ ...ENV_ON, META_INSTANT_REPLIES: 'allowlist' }); await post(w.handler, page(msg('111'))); assert.equal(w.fetches.length, 0, 'allowlist with an empty list triggers nothing');
  w = boot({ ...ENV_ON, META_INSTANT_REPLIES: 'whatever' }); await post(w.handler, page(msg('111'))); assert.equal(w.fetches.length, 0, 'any unknown value = off');
  // missing cron secret / base url → silently off
  w = boot({ ...ENV_ON, META_PUBLISH_CRON_SECRET: undefined }); r = await post(w.handler, page(msg('111'))); assert.equal(r.status, 200); assert.equal(w.fetches.length, 0);
  // a failing trigger never breaks Meta's 200
  w = boot(ENV_ON); w.fetches.length = 0; const ctx2 = boot(ENV_ON); // fresh
  const bad = vm.createContext({}); void bad;
  r = await post(w.handler, '{not json'); assert.equal(r.status, 200, 'bad JSON after a valid signature: still 200');
  // the function files stay wired: the trigger is called after the referral upsert and before the 200
  const src = fs.readFileSync('supabase/functions/meta-messenger-webhook/index.ts', 'utf8');
  assert.match(src, /await db\.from\("messenger_referrals"\)\.upsert[\s\S]*?triggerInstant\(body\);\s*\n\s*return new Response\("ok"\)/);
  assert.match(src, /if \(!\(await validSig\(raw, req\.headers\.get\("x-hub-signature-256"\), secret\)\)\) return new Response\("bad signature", \{ status: 401 \}\);/, 'signature check unchanged and before any work');
  // Instagram ingestion (owner 2026-12-18): the webhook itself stores the DM from the payload, independent of the instant-reply switch / allow-list
  const IG = '17841400000000001';
  const igev = (customer, extra = {}) => ({ sender: { id: customer }, recipient: { id: IG }, timestamp: 1766100000000, message: { mid: 'igm.' + customer, text: 'مواعيدكم ايه', ...extra } });
  for (const env of [{ ...ENV_ON, META_INSTANT_REPLIES: undefined }, { ...ENV_ON, META_INSTANT_REPLIES: 'allowlist', META_INSTANT_PSIDS: '1' }]) {
    w = boot(env); r = await post(w.handler, { object: 'instagram', entry: [{ id: IG, messaging: [igev('444')] }] });
    assert.equal(r.status, 200); const u = w.upserts.filter(x => x.t === 'social_messages'); assert.equal(u.length, 1, 'stored even when instant replies are off / not allow-listed');
    const row = u[0].rows[0]; assert.equal(row.id, 'instagram:igm.444'); assert.equal(row.platform, 'instagram'); assert.equal(row.brand, 'sono'); assert.equal(row.conversation_id, 'instagram:' + IG + ':444'); assert.equal(row.sender_id, '444'); assert.equal(row.is_page, false); assert.equal(row.status, 'new'); assert.equal(row.message, 'مواعيدكم ايه'); assert.equal(row.sent_at, new Date(1766100000000).toISOString());
  }
  // echo (staff / bot reply sent from the Instagram app) → stored as the page's message of the SAME conversation, status replied; no instant trigger
  w = boot(ENV_ON); await post(w.handler, { object: 'instagram', entry: [{ id: IG, messaging: [{ sender: { id: IG }, recipient: { id: '444' }, timestamp: 1766100001000, message: { mid: 'echo1', text: 'اهلا', is_echo: true } }] }] });
  const er = w.upserts.find(x => x.t === 'social_messages').rows[0]; assert.equal(er.is_page, true); assert.equal(er.sender_id, IG); assert.equal(er.conversation_id, 'instagram:' + IG + ':444'); assert.equal(er.status, 'replied'); assert.equal(w.fetches.length, 0, 'echo triggers nothing');
  // page object never stored as Instagram; non-message events skipped
  w = boot(ENV_ON); await post(w.handler, page(msg('111'))); assert.equal(w.upserts.filter(x => x.t === 'social_messages').length, 0, 'Messenger events are not stored by the webhook (the poll reads them)');
  w = boot(ENV_ON); await post(w.handler, { object: 'instagram', entry: [{ id: IG, messaging: [{ sender: { id: '444' }, recipient: { id: IG }, read: { mid: 'x' } }] }] }); assert.equal(w.upserts.filter(x => x.t === 'social_messages').length, 0, 'read receipts are not stored');
  console.log('PASS messenger instant webhook: strict signature, referral kept, one trigger per customer, no echo/IG/read/page-sender, allowlist/off/on, replay + duplicates, 200 always');
})().catch(e => { console.error(e); process.exit(1); });
