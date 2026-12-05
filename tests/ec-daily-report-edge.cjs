// «التقرير اليومي من الإيميلين» (PR4, help 424): the report generator with a fake Gmail + fake Claude — last 24 h only, no Spam /
// Promotions / Social, ≤ 1500 chars per mail to the model, recorded mails flagged, NOTHING of the mails stored (only the report lines + a
// Gmail link), not run when not due; and the edge shape (owner-only «اعمل تقرير النهارده دلوقتي», hourly via ec-sync). Fake mails only.
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs'), path = require('node:path'), os = require('node:os');
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ecr-'));
execFileSync('npx', ['-y', 'esbuild', 'supabase/functions/_shared/ec-daily-report.ts', '--bundle', '--format=cjs', '--log-level=error', `--outfile=${dir}/r.cjs`], { stdio: 'inherit' });
(async () => {
  const b64 = s => Buffer.from(s, 'utf8').toString('base64').replace(/\+/g, '-').replace(/\//g, '_');
  const long = 'سطر '.repeat(1000);
  const mailsById = {
    a1: { id: 'a1', threadId: 't1', labelIds: ['INBOX'], snippet: 'Invoice', payload: { headers: [{ name: 'From', value: 'CliniDo <billing@x>' }, { name: 'Subject', value: 'Invoice 900001' }], mimeType: 'text/plain', body: { data: b64(long) } } },
    a2: { id: 'a2', threadId: 't2', labelIds: ['CATEGORY_PROMOTIONS'], snippet: 'Sale', payload: { headers: [{ name: 'From', value: 'shop' }], mimeType: 'text/plain', body: { data: b64('sale') } } },
    a3: { id: 'a3', threadId: 't3', labelIds: ['INBOX'], snippet: 'Receipt', payload: { headers: [{ name: 'From', value: 'Meta' }, { name: 'Subject', value: 'Receipt' }], mimeType: 'text/plain', body: { data: b64('570 EGP') } } } };
  const urls = [], claudeBodies = [];
  global.fetch = async (url, init) => { url = String(url); urls.push(url);
    if (url.includes('oauth2')) return { ok: true, json: async () => ({ access_token: 'AT' }) };
    if (url.includes('/messages?')) return { ok: true, json: async () => ({ messages: [{ id: 'a1' }, { id: 'a2' }, { id: 'a3' }] }) };
    if (url.includes('/messages/')) { const id = url.split('/messages/')[1].split('?')[0]; return { ok: true, json: async () => mailsById[id] }; }
    if (url.includes('anthropic')) { claudeBodies.push(JSON.parse(init.body)); return { ok: true, status: 200, json: async () => ({ model: 'claude-haiku-5-5', stop_reason: 'end_turn', usage: {},
      content: [{ type: 'text', text: JSON.stringify({ summary: 'ملخص', money: [{ mail: 0, title: 'فاتورة CliniDo', detail: '2525', due_date: '2026-12-08', recorded: false }, { mail: 1, title: 'إيصال Meta', detail: 'اتسجلت', due_date: '', recorded: true }], reply: [], alerts: [], urgent: [] }) }] }) }; }
    throw new Error('unexpected ' + url); };
  globalThis.Deno = { env: { get: n => ({ ANTHROPIC_API_KEY: 'k', AI_PROVIDER: 'claude' })[n] } };
  const R = require(dir + '/r.cjs');
  const calls = []; let due = { day: '2026-12-01', due: true, recorded: ['a3'] };
  const client = { rpc: async (n, a) => { calls.push([n, a]);
    if (n === 'ec_report_due') return { data: due };
    if (n === 'ec_gmail_due') return { data: [{ id: 'g1', kind: 'center', email: 'center@example.com', token: 'RT' }] };
    if (n === 'ec_report_store') return { data: 'r1' }; return { data: null }; } };
  const env = n => ({ GOOGLE_OAUTH_CLIENT_ID: 'c', GOOGLE_OAUTH_CLIENT_SECRET: 's', ANTHROPIC_API_KEY: 'k', AI_PROVIDER: 'claude' })[n];
  const out = await R.dailyReport(client, false, env);
  assert.deepEqual(out, { ran: true, mails: 2 });
  assert.ok(urls.some(u => u.includes(encodeURIComponent(R.REPORT_QUERY))), 'last 24 h, no spam / trash / promotions / social');
  assert.equal(R.REPORT_QUERY, 'newer_than:1d -in:spam -in:trash -category:promotions -category:social');
  const input = claudeBodies[0].messages[0].content;
  const lines = input.split('\n').map(l => JSON.parse(l));
  assert.equal(lines.length, 2, 'the promotions mail is skipped'); assert.ok(lines[0].text.length <= 1500, '≤ 1500 chars per mail');
  assert.equal(lines[1].recorded, true, 'already recorded mail is flagged');
  assert.equal(claudeBodies[0].model, 'claude-haiku-5-5');
  const stored = calls.find(c => c[0] === 'ec_report_store')[1].p;
  assert.equal(stored.mail_count, 2); assert.equal(stored.sections[0].items[0].link, 'https://mail.google.com/mail/u/center%40example.com/#all/t1');
  const s = JSON.stringify(stored); assert.ok(!s.includes('سطر سطر') && !s.includes('570 EGP') && !s.includes('billing@x'), 'no mail content stored — only the report lines');
  due = { day: '2026-12-01', due: false, recorded: [] }; calls.length = 0;
  assert.deepEqual(await R.dailyReport(client, false, env), { ran: false }); assert.ok(!calls.some(c => c[0] === 'ec_report_store'), 'not due → nothing');
  const fn = fs.readFileSync('supabase/functions/ec-gmail/index.ts', 'utf8');
  assert.match(fn, /if \(body\.action === "report_now"\) \{\s+if \(!me\.roles\.includes\("super_admin"\)\)/);
  assert.match(fs.readFileSync('supabase/functions/ec-sync/index.ts', 'utf8'), /await dailyReport\(db\(\)\)/);
  assert.ok(!/console\.(log|error)\(/.test(fs.readFileSync('supabase/functions/_shared/ec-daily-report.ts', 'utf8')), 'logs nothing');
  assert.match(fs.readFileSync('assets/js/app.js', 'utf8'), /type==='ec_daily_report'/);
  console.log('PASS daily report: last 24 h without spam/promotions/social, ≤1500 chars per mail, recorded flagged, only the report stored, owner-only now, hourly hook.');
})().catch(e => { console.error(e); process.exitCode = 1; });
