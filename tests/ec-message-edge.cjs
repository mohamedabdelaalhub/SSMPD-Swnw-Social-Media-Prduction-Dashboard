// «إضافة سحبة من رسالة» (PR2, help 424): ec-message edge function shape + the shared llm helper sending a picture (vision) to Claude and
// to the OpenAI fallback, with the text-only request unchanged. Fake data only.
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs'), path = require('node:path'), os = require('node:os');
const ts = require('typescript');
const out = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'llm-')), 'llm.cjs');
execFileSync('npx', ['-y', 'esbuild', 'supabase/functions/_shared/llm.ts', '--bundle', '--format=cjs', '--log-level=error', `--outfile=${out}`], { stdio: 'inherit' });
const L = require(out);
(async () => {
  const schema = { type: 'object', additionalProperties: false, required: ['amount'], properties: { amount: { type: 'string' } } };
  const sent = [];
  const fetchImpl = async (url, init) => { sent.push({ url: String(url), body: JSON.parse(init.body) });
    return String(url).includes('anthropic') ? { ok: true, status: 200, json: async () => ({ model: 'claude-haiku-5-5', stop_reason: 'end_turn', content: [{ type: 'text', text: '{"amount":"10.00"}' }], usage: {} }) }
      : { ok: true, status: 200, json: async () => ({ model: 'gpt-5-mini', output_text: '{"amount":"10.00"}', usage: {} }) }; };
  const base = { fn: 'ec-message', system: 'S', input: 'Read this', schemaName: 'bank_message', schema, claudeModel: 'claude-haiku-5-5', openaiModel: 'gpt-5-mini', fetchImpl, record: () => {} };
  let r = await L.llmJson({ ...base, images: [{ mediaType: 'image/png', data: 'AAAA' }], env: n => ({ AI_PROVIDER: 'claude', ANTHROPIC_API_KEY: 'k' })[n] });
  assert.equal(r.ok, true);
  assert.deepEqual(sent[0].body.messages[0].content, [{ type: 'image', source: { type: 'base64', media_type: 'image/png', data: 'AAAA' } }, { type: 'text', text: 'Read this' }]);
  r = await L.llmJson({ ...base, images: [{ mediaType: 'image/png', data: 'AAAA' }], env: n => ({ AI_PROVIDER: 'openai', OPENAI_API_KEY: 'k' })[n] });
  assert.deepEqual(sent[1].body.input, [{ role: 'user', content: [{ type: 'input_text', text: 'Read this' }, { type: 'input_image', image_url: 'data:image/png;base64,AAAA' }] }]);
  r = await L.llmJson({ ...base, env: n => ({ AI_PROVIDER: 'claude', ANTHROPIC_API_KEY: 'k' })[n] });
  assert.equal(sent[2].body.messages[0].content, 'Read this', 'text-only request unchanged');
  // the edge function
  const f = 'supabase/functions/ec-message/index.ts', c = fs.readFileSync(f, 'utf8');
  const ast = ts.createSourceFile(f, c, ts.ScriptTarget.ES2022, true, ts.ScriptKind.TS);
  assert.equal(ast.parseDiagnostics.length, 0, f + ' parses');
  assert.match(c, /ALLOWED_ROLES = \["financial_manager", "super_admin"\]/);
  assert.match(c, /const BUCKET = "ec-message-originals"/); assert.match(c, /createSignedUrl\(o\.path, 120\)/);
  assert.match(c, /claudeModel: "claude-haiku-5-5"/, 'internal use → Haiku 5.5 (owner decision)');
  assert.ok(!/console\.(log|error)\(/.test(c), 'never logs the message, the picture or a key');
  for (const k of ['date', 'time', 'amount', 'currency', 'original_amount', 'exchange_rate', 'vendor', 'card_last4', 'card_type', 'op_code', 'available_balance', 'bank_sender', 'full_text'])
    assert.match(c, new RegExp('"' + k + '"'), 'extracts ' + k);
  const mig = fs.readFileSync('supabase/migrations/20261201160000_finance_expenses_messages.sql', 'utf8');
  assert.match(mig, /'ec-message-originals', 'ec-message-originals', false/, 'private bucket');
  assert.ok(!/create policy[^;]*ec-message-originals/.test(mig), 'no storage policy: service role only');
  assert.match(mig, /message_retention_days int not null default 180/);
  const sync = fs.readFileSync('supabase/functions/ec-sync/index.ts', 'utf8'); assert.match(sync, /ec_message_due_cleanup/); assert.match(sync, /ec_message_mark_deleted/);
  console.log('PASS ec-message: vision request (Claude + OpenAI fallback), text unchanged, edge function roles / private bucket / Haiku / no logging, retention cleanup in ec-sync.');
})().catch(e => { console.error(e); process.exitCode = 1; });
