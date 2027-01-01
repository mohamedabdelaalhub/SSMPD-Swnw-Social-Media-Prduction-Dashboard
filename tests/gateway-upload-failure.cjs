// ci:fast
// claude-automation (the gateway) — 2026-12-06 incident: upload_image / upload_cover answered 502 with no trace in the server
// logs. The gateway logs storage's own status + message and returns storage_status,
// storage_error and a hint. Pure helpers from the real source; no network.
const ts = require('typescript'), fs = require('fs'), assert = require('assert/strict');
const src = fs.readFileSync('supabase/functions/claude-automation/index.ts', 'utf8');
const cls = src.match(/export class StorageUploadError[\s\S]*?\n}\n/)[0];
const fn = src.match(/export function describeUploadFailure[\s\S]*?\n}\n/)[0];
const ex = {}; new Function('exports', ts.transpileModule(cls + fn, { compilerOptions: { target: 99, module: 1 } }).outputText)(ex);
const E = ex.StorageUploadError, d = ex.describeUploadFailure;
const rls = d('upload_image', new E('content-designs', 'a/b/output.png', 400, '{"statusCode":"403","error":"Unauthorized","message":"new row violates row-level security policy"}'));
assert.equal(rls.ok, false); assert.equal(rls.storage_status, 400); assert.equal(rls.bucket, 'content-designs'); assert.equal(rls.op, 'upload_image');
assert.equal(rls.path, 'a/b/output.png'); assert.match(rls.storage_error, /row-level security/);
assert.match(rls.hint, /RLS/); assert.match(rls.error, /^upload 400 /, 'error text unchanged for existing callers');
assert.match(d('upload_cover', new E('content-designs', 'p', 404, '{"error":"Bucket not found"}')).hint, /missing/);
assert.match(d('upload_image', new E('content-designs', 'p', 400, 'mime type image/png is not supported')).hint, /content type/);
assert.match(d('upload_image', new E('content-designs', 'p', 413, 'Payload too large')).hint, /size limit/);
assert.match(d('upload_image', new E('content-designs', 'p', 500, 'EACCES: permission denied, open')).hint, /storage server error/);
assert.match(d('upload_image', new E('content-designs', 'p', 409, 'Duplicate')).hint, /storage answered 409/);
// 500, not 502: Cloudflare swaps a 502 for its own page, so the 2026-12-30 run never saw why its cover was refused. The answer is logged too.
assert.match(src, /if \(e instanceof StorageUploadError\) \{[\s\S]*?console\.error\("claude-automation upload failed"[\s\S]*?return json\(out, 500\);/);
assert.match(src, /throw new StorageUploadError\(bucket, path, r\.status,/);
// the sign-in: a link cancelled by another call at the same moment gets a fresh one instead of failing the upload
(async () => {
const login = src.match(/async function claudeSession[\s\S]*?\n}\n/)[0];
const links = []; let good = 2;
const env = { console: { error() {} }, SB: 's', ANON: 'a', CLAUDE_EMAIL: 'c@x', setTimeout: f => f(), Math, Promise,
  createClient: () => ({ auth: { signInWithPassword: async () => ({ data: {}, error: { message: 'captcha' } }), verifyOtp: async ({ token_hash }) => token_hash === 'h' + good ? { data: { session: { access_token: 'jwt' } } } : { data: {}, error: { message: 'Email link is invalid or has expired' } } } }) };
const run = new Function(...Object.keys(env), ts.transpileModule(login, { compilerOptions: { target: 99 } }).outputText + '\nreturn claudeSession;')(...Object.values(env));
const admin = { auth: { admin: { generateLink: async () => { links.push(1); return { data: { properties: { hashed_token: 'h' + links.length } } }; } } } };
assert.equal(await run(admin, 'p'), 'jwt'); assert.equal(links.length, 2, 'second link worked');
links.length = 0; good = 99; assert.equal(await run(admin, 'p'), null); assert.equal(links.length, 4, 'gives up after 4');
console.log('PASS gateway upload failure: storage status/message logged + returned (storage_status, storage_error, hint) as 500; sign-in retried with a fresh link');
})().catch(e => { console.error(e); process.exitCode = 1; });
