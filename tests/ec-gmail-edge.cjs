// «الإيميلات المربوطة» (PR3, help 424): the shared Gmail reader (query only the account's senders, plain text from the mail, receipt →
// raw rows without card digits in the key, a platform invoice → claim + case lines), the PDF request to Claude, and the edge function
// shape (read-only scope, super admin links, FM / SA read now, nothing logged). Fake mails only.
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs'), path = require('node:path'), os = require('node:os');
const ts = require('typescript');
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ecg-'));
execFileSync('npx', ['-y', 'esbuild', 'supabase/functions/_shared/ec-gmail.ts', '--bundle', '--format=cjs', '--log-level=error', `--outfile=${dir}/g.cjs`], { stdio: 'inherit' });
execFileSync('npx', ['-y', 'esbuild', 'supabase/functions/_shared/llm.ts', '--bundle', '--format=cjs', '--log-level=error', `--outfile=${dir}/l.cjs`], { stdio: 'inherit' });
const G = require(dir + '/g.cjs'), L = require(dir + '/l.cjs');
(async () => {
  const q = G.senderQuery({ senders: ['facebookmail.com', 'payments-noreply@google.com', 'bad"; rm'], read_after: '2026-11-01T00:00:00Z', last_sync_at: null });
  assert.match(q, /^from:\(facebookmail\.com OR payments-noreply@google\.com OR badrm\) after:\d+ -in:spam -in:trash$/);
  const b64 = s => Buffer.from(s, 'utf8').toString('base64').replace(/\+/g, '-').replace(/\//g, '_');
  const t = G.mailText({ mimeType: 'multipart/mixed', parts: [{ mimeType: 'text/html', body: { data: b64('<p>Receipt</p><style>x{}</style><div>Amount: 570.00 EGP</div>') } },
    { mimeType: 'application/pdf', filename: 'invoice.pdf', body: { attachmentId: 'att1', size: 1000 } }] });
  assert.equal(t.text, 'Receipt\nAmount: 570.00 EGP'); assert.deepEqual(t.pdfs, [{ id: 'att1', size: 1000, name: 'invoice.pdf' }]);
  const rows = G.toRows('18c0aa11bb22cc33', { kind: 'card_charge', charges: [{ date: '2026-12-07', time: '10:00', amount: '570.00', currency: 'EGP', original_amount: '', original_currency: '',
    vendor: 'Meta Platforms', card_last4: '4650', op_code: 'ABCD1234', account_ref: '7508', description: 'إعلان' }, { date: '', amount: '1' }] });
  assert.equal(rows.length, 1); assert.equal(rows[0].tab, 'tx'); assert.equal(rows[0].row_key, 'gmail|18c0aa11bb22cc33|1');
  assert.equal(rows[0].match_key, '2026-12-07|570.00|ABCD1234'); assert.ok(!rows[0].row_key.includes('4650'));
  const cl = G.toRows('18c0aa11bb22cc44', { kind: 'claim', claim: { platform: 'CliniDo', claim_no: '900001', month: '2026-11', claim_date: '2026-12-01', due_date: '2026-12-08', amount: '1000' },
    claim_lines: [{ doctor: 'د. دكتور أول', patient: 'مريض تجريبي', visit_date: '2026-11-04', service: 'كشف', price: '1000', visit_status: 'ناجحة', percent: '25', commission: '250', line_no: '1' },
      { doctor: 'د. دكتور أول', patient: 'مريض تاني', visit_date: '2026-11-05', service: 'كشف', price: '1000', visit_status: 'لم تتم', percent: '25', commission: '0', line_no: '2' }] });
  assert.deepEqual(cl.map(r => r.tab + ':' + r.row_key), ['claims:clinido|900001', 'claim_lines:clinido|900001|1', 'claim_lines:clinido|900001|2'], 'same keys as the sheet rows');
  assert.equal(cl[2].payload.visit_status, 'failed');
  assert.deepEqual(G.toRows('x', { kind: 'other' }), []);
  // PDF → Claude document block / OpenAI input_file
  const sent = []; const fetchImpl = async (url, init) => { sent.push(JSON.parse(init.body)); return { ok: true, status: 200, json: async () => (String(url).includes('anthropic')
    ? { model: 'm', stop_reason: 'end_turn', content: [{ type: 'text', text: '{"a":"1"}' }], usage: {} } : { model: 'm', output_text: '{"a":"1"}', usage: {} }) }; };
  const base = { fn: 'ec-gmail', system: 'S', input: 'mail', schemaName: 'x', schema: { type: 'object', additionalProperties: false, required: ['a'], properties: { a: { type: 'string' } } },
    claudeModel: 'claude-haiku-5-5', openaiModel: 'gpt-5-mini', fetchImpl, record: () => {}, documents: [{ mediaType: 'application/pdf', data: 'JVBE' }] };
  await L.llmJson({ ...base, env: n => ({ AI_PROVIDER: 'claude', ANTHROPIC_API_KEY: 'k' })[n] });
  assert.deepEqual(sent[0].messages[0].content[0], { type: 'document', source: { type: 'base64', media_type: 'application/pdf', data: 'JVBE' } });
  await L.llmJson({ ...base, env: n => ({ AI_PROVIDER: 'openai', OPENAI_API_KEY: 'k' })[n] });
  assert.equal(sent[1].input[0].content[1].type, 'input_file');
  // edge function + shared module source checks
  for (const f of ['supabase/functions/ec-gmail/index.ts', 'supabase/functions/_shared/ec-gmail.ts', 'supabase/functions/ec-sync/index.ts']) {
    const c = fs.readFileSync(f, 'utf8'); const ast = ts.createSourceFile(f, c, ts.ScriptTarget.ES2022, true, ts.ScriptKind.TS);
    assert.equal(ast.parseDiagnostics.length, 0, f + ' parses'); assert.ok(!/console\.(log|error)\(/.test(c), f + ' logs nothing');
  }
  const fn = fs.readFileSync('supabase/functions/ec-gmail/index.ts', 'utf8'), sh = fs.readFileSync('supabase/functions/_shared/ec-gmail.ts', 'utf8');
  assert.match(fn, /SCOPE = "https:\/\/www\.googleapis\.com\/auth\/gmail\.readonly"/); assert.ok(!/gmail\.(modify|send|compose)|mail\.google\.com\/"/.test(fn + sh), 'read-only scope only');
  assert.ok(!/messages\/[^`"]*\/(modify|trash|send)|\bmethod: "(DELETE|PUT|PATCH)"/.test(sh), 'never modifies a mailbox');
  assert.match(fn, /roles\.includes\("super_admin"\)\) return json\(\{ error: "ربط الإيميل للمالك/);
  assert.match(sh, /a\.senders\.some\(\(x\) => from\.toLowerCase\(\)\.includes/, 'sender filter re-checked per mail');
  assert.match(fs.readFileSync('supabase/functions/ec-sync/index.ts', 'utf8'), /await syncGmail\(db\(\)\)/);
  console.log('PASS ec-gmail: sender-only query, text from html, receipt/claim rows with sheet-compatible keys, PDF to Claude/OpenAI, read-only scope, SA links, no logging.');
})().catch(e => { console.error(e); process.exitCode = 1; });
