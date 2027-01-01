// ci:fast
// server/ask-push/ask-push.mjs: the RFC 8291 example byte for byte, a phone that opens the message with its own key, the RFC 8292 signature, the only addresses it calls (never an inner
// one, never a redirect), what is tried again and what is not, and one run: counts in the log, no address and no key. Every key here is made in memory and thrown away.
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import { encrypt, vapid, send, run, newKey, readKey, safeAddress } from '../server/ask-push/ask-push.mjs';
const raw = s => Buffer.from(s, 'base64url'), b64 = b => Buffer.from(b).toString('base64url');

// RFC 8291, appendix A (published example values, not a key of ours)
const ex = encrypt('When I grow up, I want to be a watermelon', 'BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4', 'BTBZMqHH6r4Tts7J_aSIgg', { salt: raw('DGv6ra1nlYgDCS1FRnbzlw'), own: raw('yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw') });
assert.equal(b64(ex), 'DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN');

const phone = () => { const e = crypto.createECDH('prime256v1'); e.generateKeys(); const auth = crypto.randomBytes(16);
  return { p256dh: b64(e.getPublicKey()), auth: b64(auth), open(body) { const salt = body.subarray(0, 16), len = body[20], own = body.subarray(21, 21 + len), hk = (i, s, f, n) => Buffer.from(crypto.hkdfSync('sha256', i, s, f, n));
    const ikm = hk(e.computeSecret(own), auth, Buffer.concat([Buffer.from('WebPush: info\0'), e.getPublicKey(), own]), 32), c = body.subarray(21 + len), x = crypto.createDecipheriv('aes-128-gcm', hk(ikm, salt, 'Content-Encoding: aes128gcm\0', 16), hk(ikm, salt, 'Content-Encoding: nonce\0', 12));
    x.setAuthTag(c.subarray(-16)); const t = Buffer.concat([x.update(c.subarray(0, -16)), x.final()]); assert.equal(t.at(-1), 2); return JSON.parse(t.subarray(0, -1)); } }; };
const key = newKey(), A = phone(), B = phone(), Q = '00000000-0000-4000-8000-000000000001';
assert.deepEqual([raw(key.public).length, raw(key.public)[0], raw(key.private).length], [65, 4, 32]); assert.match(key.public, /^B[A-Za-z0-9_-]{86}$/);
for (let i = 0; i < 300; i++) assert.equal(raw(newKey().private).length, 32);

const now = Date.now(), t = vapid('https://web.push.apple.com', key, now), [, h, p, s, k] = /^vapid t=([\w-]+)\.([\w-]+)\.([\w-]+), k=([\w-]+)$/.exec(t);
const pub = crypto.createPublicKey({ format: 'jwk', key: { kty: 'EC', crv: 'P-256', x: b64(raw(k).subarray(1, 33)), y: b64(raw(k).subarray(33)) } });
assert.equal(crypto.verify('sha256', Buffer.from(h + '.' + p), { key: pub, dsaEncoding: 'ieee-p1363' }, raw(s)), true);
const claim = JSON.parse(raw(p)); assert.equal(claim.aud, 'https://web.push.apple.com'); assert(claim.exp * 1000 > now && claim.exp * 1000 < now + 24 * 3600e3); assert.match(claim.sub, /^https:/);

// addresses: the four services only
for (const a of ['http://fcm.googleapis.com/x', 'https://127.0.0.1/x', 'https://[::1]/x', 'https://169.254.169.254/latest', 'https://localhost/x', 'https://fcm.googleapis.com:8443/x', 'https://fcm.googleapis.com@10.0.0.1/x', 'https://fcm.googleapis.com.invalid.test/x', 'https://a.b.notify.windows.com/x', 'file:///etc/passwd', 'nothing', '']) assert.equal(safeAddress(a), null, a);
for (const a of ['https://fcm.googleapis.com/fcm/send/x', 'https://updates.push.services.mozilla.com/wpush/v2/x', 'https://web.push.apple.com/x', 'https://wns2-par02p.notify.windows.com/w/?token=x']) assert(safeAddress(a), a);
const item = (o = {}) => ({ id: 1, address: 'https://fcm.googleapis.com/fcm/send/SECRETADDRESS', p256dh: A.p256dh, auth: A.auth, life: 46800, n: 1, q: Q, d: false, ...o });
const net = codes => { const calls = []; return { calls, fetch: async (url, o) => { calls.push([url, o]); const c = codes.shift(); if (c instanceof Error) throw c; return { status: c ?? 201, body: { cancel: async () => {} } }; }, wait: async () => {} }; };
let x = net([]); assert.equal(await send(item({ address: 'https://10.0.0.5/x' }), key, x), 0); assert.equal(x.calls.length, 0, 'an inner address is never called');
x = net([201]); assert.equal(await send(item(), key, x), 201); const [url, o] = x.calls[0]; assert.deepEqual([url, o.method, o.redirect, o.headers.TTL, o.headers['Content-Encoding'], o.headers.Topic], [item().address, 'POST', 'manual', '43200', 'aes128gcm', 'claude-ask']); assert(o.signal);
assert.deepEqual(A.open(o.body), { n: 1, q: Q }); assert.throws(() => B.open(o.body), 'another phone can not read it');
x = net([]); await send(item({ q: null, d: true, n: 3 }), key, x); assert.deepEqual(A.open(x.calls[0][1].body), { n: 3, d: true });
x = net([]); await send(item({ b: 'فرع تجربة' }), key, x); assert.deepEqual(A.open(x.calls[0][1].body), { n: 1, q: Q, b: 'فرع تجربة' }, 'the branch, inside the encrypted part');
for (const [codes, want, calls] of [[[429, 503, 201], 201, 3], [[500, 500, 500, 201], 500, 3], [[410], 410, 1], [[404], 404, 1], [[403], 403, 1], [[307], 307, 1], [[new Error('timeout'), 201], 0, 1]]) { x = net([...codes]); assert.equal(await send(item(), key, x), want); assert.equal(x.calls.length, calls, String(codes)); }
x = net([]); assert.equal(await send(item({ p256dh: b64(Buffer.concat([Buffer.from([4]), Buffer.alloc(64)])) }), key, x), 0, 'a broken phone key'); assert.equal(x.calls.length, 0);

// one run: ask, send, write down; a phone that fails stops nobody; the log has no address and no key
const said = [], log = m => said.push(m), db = due => { const text = []; return { text, sql: async q => { text.push(q); return /push_due/.test(q) ? [{ due }] : []; } }; };
let d = db([]); x = net([]); assert.deepEqual(await run({ ...d, key, ...x, log }), []); assert.equal(d.text.length, 1); assert.equal(said.length, 0);
d = db(Array.from({ length: 12 }, (_, i) => item({ id: i + 1, ...(i === 1 ? { address: 'https://evil.invalid.test/x' } : {}) }))); x = net([new Error('no network'), 410]); const r = await run({ ...d, key, ...x, log });
assert.equal(r.length, 12); assert.equal(x.calls.length, 11); assert.equal(d.text.length, 3); assert.match(d.text[1], /^select modreq\.push_result\(v\.id, v\.code\) as r from \(values \(1::bigint, 0::int\), \(2::bigint, 0::int\), \(3::bigint, 410::int\)/);
d = db(JSON.stringify([item()])); assert.equal((await run({ ...d, key, ...net([]), log })).length, 1, 'the answer as text');
assert(!/SECRET|googleapis/.test(said.join()) && !said.join().includes(key.private) && !said.join().includes(A.auth)); assert.match(said[0], /12 sent/);

// the key file: refused when others can read it, or when it is not whole (a stand-in for the disk: no key is written)
const disk = (mode, k) => ({ statSync: () => ({ mode }), readFileSync: () => JSON.stringify(k) }); assert.equal(readKey('k', disk(0o100600, key)).public, key.public); assert.throws(() => readKey('k', disk(0o100644, key)), /readable by others/); assert.throws(() => readKey('k', disk(0o100600, { ...key, private: 'x' })), /not whole/);
const src = fs.readFileSync(new URL('../server/ask-push/ask-push.mjs', import.meta.url), 'utf8'); assert.match(src, /flag: 'wx', mode: 0o600/);
console.log('PASS ask-push sender: RFC 8291 example, only that phone opens it, signature, known push services only, no redirect, what is tried again, one run, a quiet log, the key file.');
