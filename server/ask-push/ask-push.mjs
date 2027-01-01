// Sends the phone notifications of «كلود بيسألك» (owner 2026-12-26). One short run, started every 20 seconds by ask-push.timer; plain Node, no packages.
//   1. asks the database what to send now: select modreq.push_due()   (what it returns is already written down as told, so nothing is ever sent twice)
//   2. sends each one as an encrypted web push (RFC 8291 / 8292) to the browser's own push service, and to nowhere else
//   3. writes the answers back: modreq.push_result(id, code) — 404 / 410 removes the device
// It asks nothing of the question's own functions: when it is stopped or fails, questions and answers go on as before.
// Never printed: an address, a key, or a line of the database's answer. The log has counts and status codes only.
//   node ask-push.mjs                      one run
//   node ask-push.mjs --new-key <file>     makes the key pair, once, in a new file only this user can read; prints the PUBLIC key only
// ASK_PUSH_KEY = the key file (default ~/.config/swnw/secrets/ask-push.json) · ASK_PUSH_SQL = the command that runs one SQL text and prints JSON rows (default ~/claude-work/bin/swnw-sql)
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { pathToFileURL } from 'node:url';

const b64 = b => Buffer.from(b).toString('base64url'), raw = s => Buffer.from(String(s), 'base64url');
const HOSTS = /^(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|web\.push\.apple\.com|[a-z0-9-]{1,40}\.notify\.windows\.com)$/;

export function newKey(subject = 'https://dashboard.swnwclinics.com') {
  const e = crypto.createECDH('prime256v1'); e.generateKeys();
  return { public: b64(e.getPublicKey()), private: b64(Buffer.concat([Buffer.alloc(32), e.getPrivateKey()]).subarray(-32)), subject };
}
/** The database checks the address when it is saved; the server checks it again before it calls it. */
export function safeAddress(address) {
  let u; try { u = new URL(address); } catch { return null; }
  return u.protocol === 'https:' && !u.port && !u.username && !u.password && HOSTS.test(u.hostname) ? u : null;
}
/** RFC 8291: the body only that browser can open. salt / own are given by the test of the RFC's example only. */
export function encrypt(plain, p256dh, auth, { salt = crypto.randomBytes(16), own = null } = {}) {
  const e = crypto.createECDH('prime256v1'); if (own) e.setPrivateKey(own); else e.generateKeys();
  const theirs = raw(p256dh), mine = e.getPublicKey(), hk = (ikm, s, info, n) => Buffer.from(crypto.hkdfSync('sha256', ikm, s, info, n));
  const ikm = hk(e.computeSecret(theirs), raw(auth), Buffer.concat([Buffer.from('WebPush: info\0'), theirs, mine]), 32);
  const c = crypto.createCipheriv('aes-128-gcm', hk(ikm, salt, Buffer.from('Content-Encoding: aes128gcm\0'), 16), hk(ikm, salt, Buffer.from('Content-Encoding: nonce\0'), 12));
  const size = Buffer.alloc(4); size.writeUInt32BE(4096);
  return Buffer.concat([salt, size, Buffer.from([mine.length]), mine, c.update(Buffer.concat([Buffer.from(plain), Buffer.from([2])])), c.final(), c.getAuthTag()]);
}
/** RFC 8292: who is sending. */
export function vapid(origin, key, now = Date.now()) {
  const pub = raw(key.public), sign = crypto.createPrivateKey({ format: 'jwk', key: { kty: 'EC', crv: 'P-256', x: b64(pub.subarray(1, 33)), y: b64(pub.subarray(33, 65)), d: key.private } });
  const head = b64(JSON.stringify({ typ: 'JWT', alg: 'ES256' })) + '.' + b64(JSON.stringify({ aud: origin, exp: Math.floor(now / 1000) + 6 * 3600, sub: key.subject }));
  return `vapid t=${head}.${b64(crypto.sign('sha256', Buffer.from(head), { key: sign, dsaEncoding: 'ieee-p1363' }))}, k=${key.public}`;
}
/** One device. The push service's status code; 0 = refused here, or no answer. Tried again only when the service itself said «not taken» (429 / 5xx): then it was not sent. */
export async function send(item, key, { fetch = globalThis.fetch, wait = ms => new Promise(r => setTimeout(r, ms)) } = {}) {
  const u = safeAddress(item.address); if (!u) return 0;
  let body, sender; try { body = encrypt(JSON.stringify({ n: item.n, q: item.q || undefined, d: item.d === true || undefined, b: item.b || undefined }), item.p256dh, item.auth); sender = vapid(u.origin, key); } catch { return 0; }
  let code = 0;
  for (const pause of [0, 1500, 4000]) {
    if (pause) await wait(pause);
    try {
      const r = await fetch(u.href, { method: 'POST', redirect: 'manual', signal: AbortSignal.timeout(10000), body,
        headers: { Authorization: sender, 'Content-Encoding': 'aes128gcm', 'Content-Type': 'application/octet-stream', TTL: String(Math.max(60, Math.min(43200, Number(item.life) || 60))), Urgency: 'high', Topic: 'claude-ask' } });
      code = r.status; try { await r.body?.cancel(); } catch { /* the answer's text is not needed */ }
    } catch { return 0; }   // it may have arrived: not tried again
    if (code !== 429 && code < 500) return code;
  }
  return code;
}
export async function run({ sql, key, fetch, wait, log = console.log }) {
  const rows = await sql('select modreq.push_due() as due'); let due = rows?.[0]?.due ?? []; if (typeof due === 'string') due = JSON.parse(due);
  if (!due.length) return [];
  const out = [];
  for (let i = 0; i < due.length; i += 10) {
    const part = due.slice(i, i + 10), codes = await Promise.all(part.map(x => send(x, key, { fetch, wait })));
    const got = part.map((x, j) => [Number(x.id), Number(codes[j])]).filter(([id]) => Number.isSafeInteger(id)); out.push(...got);
    const text = `select modreq.push_result(v.id, v.code) as r from (values ${got.map(([id, c]) => `(${id}::bigint, ${c}::int)`).join(', ')}) v(id, code)`;
    await sql(text).catch(() => sql(text)).catch(() => log('ask-push: the answers were not written down'));
  }
  log(`ask-push: ${out.length} sent, answers ${out.map(x => x[1]).join(' ')}`);
  return out;
}

export function readKey(file, f = fs) {
  if (f.statSync(file).mode & 0o077) throw new Error('the key file is readable by others');
  const k = JSON.parse(f.readFileSync(file, 'utf8')); if (raw(k.public).length !== 65 || raw(k.private).length !== 32 || !/^(https:|mailto:)/.test(k.subject)) throw new Error('the key file is not whole');
  return k;
}
const command = cmd => text => new Promise((ok, no) => execFile(cmd, [text], { timeout: 30000, maxBuffer: 8e6 }, (e, stdout) => {
  if (e) return no(new Error('the database command failed (' + (e.code ?? e.signal) + ')'));   // never its text
  try { ok(JSON.parse(stdout || '[]')); } catch { no(new Error('the database command did not answer in JSON')); }
}));

if (process.argv[1] && import.meta.url === pathToFileURL(fs.realpathSync(process.argv[1])).href) {
  const home = os.homedir(), at = process.argv.indexOf('--new-key');
  try {
    if (at > 0) { const k = newKey(); fs.writeFileSync(path.resolve(process.argv[at + 1]), JSON.stringify(k), { flag: 'wx', mode: 0o600 }); console.log(k.public); }
    else await run({ sql: command(process.env.ASK_PUSH_SQL || path.join(home, 'claude-work/bin/swnw-sql')), key: readKey(process.env.ASK_PUSH_KEY || path.join(home, '.config/swnw/secrets/ask-push.json')) });
  } catch (e) { console.error('ask-push:', e.message); process.exitCode = 1; }
}
