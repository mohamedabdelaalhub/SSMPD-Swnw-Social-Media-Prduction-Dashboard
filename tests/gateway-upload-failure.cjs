// ci:fast
// claude-automation (the gateway) — 2026-12-06 incident: upload_image / upload_cover answered 502 with no trace in the server
// logs. The gateway now keeps 502 (callers unchanged) but logs storage's own status + message and returns storage_status,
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
// the gateway keeps answering 502 for upload failures and logs the storage answer
assert.match(src, /if \(e instanceof StorageUploadError\) \{[\s\S]*?console\.error\("claude-automation upload failed"[\s\S]*?return json\(out, 502\);/);
assert.match(src, /throw new StorageUploadError\(bucket, path, r\.status,/);
console.log('PASS gateway upload failure: storage status/message logged + returned (storage_status, storage_error, hint), still 502');
