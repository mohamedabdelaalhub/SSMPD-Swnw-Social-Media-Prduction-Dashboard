// Not a CI test — owner rule 2026-12-13: a new screen is screenshot-checked INSIDE the real dashboard shell (index.html, every real script +
// stylesheet, sidebar, header) at 1440 and 390 before anyone calls it ready. Fake backend (tests/helpers/approval-finance-mock.cjs), super admin.
// usage: node tests/approval-cases-shell-shots.cjs <role> <width> <out.png> [empty] [section]   (BIG=1 → very large numbers in the tiles)
const fs = require('fs'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..');
const MIME = { '.js': 'text/javascript', '.cjs': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
const [role = 'accountant', W = '1440', OUT = '/tmp/x.png', EMPTY = '', SECTION = 'approval-cases'] = process.argv.slice(2);
(async () => {
  const b = await chromium.launch({ args: ['--no-sandbox'] }); const phone = +W < 500;
  const ctx = await b.newContext({ viewport: { width: +W, height: phone ? 844 : 900 }, isMobile: phone, hasTouch: phone, deviceScaleFactor: 2 }); const page = await ctx.newPage(); const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(ROOT, u);
    if (!fs.existsSync(f)) return r.fulfill({ status: 404, body: '' }); r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }); });
  await page.route(/^https?:\/\/(?!app\.test)/, r => { if (/supabase-js/.test(r.request().url())) return r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }); r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }); });
  const mock = fs.readFileSync(ROOT + '/tests/helpers/approval-finance-mock.cjs', 'utf8');
  await page.addInitScript(([role, mock, empty]) => {
    eval(mock); window.__big = !!(location.hash||'').match(/big/) || window.__BIG; const sink = {}; window.__facInstall(sink, { role }); const facRpc = sink.SSMPDDb.client.rpc;
    const ME = { id: 'admin-1', user_id: 'user-1', email: 'a@b.c', name: 'محمد عبدالعال', role: 'super_admin', active: true, created_at: new Date().toISOString() };
    function q(t) { const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
    window.__calls = [];
    window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signInWithPassword: () => Promise.resolve({ data: {}, error: null }), signOut: () => Promise.resolve({}), onAuthStateChange: () => {} },
      rpc: (n, a) => { window.__calls.push(n);
        if (n === 'clinic_finance_approval_cases' || n === 'clinic_finance_patient_bank_command' || n === 'clinic_reception_approval') {
          if (empty && n === 'clinic_finance_approval_cases') return Promise.resolve({ data: { rows: [], summary: { temp_waiting_count: 0, temp_waiting_total: 0, waiting_confirm: 0, waiting_approval: 0, waiting_transfer: 0, late_rejected: 0 } }, error: null });
          return facRpc(n, a).then(r => { if (window.__big && r && r.data && r.data.summary) { r.data.summary.temp_waiting_total = 1250000; r.data.summary.temp_waiting_count = 1234; r.data.summary.waiting_approval = 12345; } return r; }); }
        if (n === 'clinic_finance_snapshot') return Promise.resolve({ data: {can_create:true,can_review:true,me:ME.id,closed_through:'2026-10-31',registers:[],shifts:[],invoices:[],payments:[],requests:[],trial:[],entries:[],audit:[],disbursements:[],suppliers:[],doctor_contracts:[],employment_contracts:[]}, error: null });
        return Promise.resolve({ data: n === 'list_admins_basic' ? [ME] : null, error: null }); },
      storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
  }, [role, mock, EMPTY === 'empty']);
  await page.goto('https://app.test/' + (process.env.BIG ? '#big' : '')); await page.waitForSelector('#view-container', { timeout: 30000 });
  await page.addStyleTag({ content: '.usage-notice{display:none!important}' });
  await page.waitForTimeout(800);
  const tab = await page.evaluate(() => { const b = document.querySelector('[data-tab="accounting"]'); if (b) { b.click(); return 'click'; } if (window.SSMPDGotoTab) { window.SSMPDGotoTab('accounting'); return 'goto'; } return 'none'; });
  await page.waitForTimeout(1500);
  if (phone) { const o = await page.$('[data-acs-open]'); if (o) { await o.click(); await page.waitForTimeout(500); } }
  const go = await page.$('[data-acs-go="' + SECTION + '"]'); if (go) { await go.click(); } 
  await page.waitForTimeout(1800);
  await page.screenshot({ path: OUT, fullPage: false });
  const info = await page.evaluate(() => ({ over: [...document.querySelectorAll('.fac-kpi')].map(k => { const b = k.querySelector('b'); const kr = k.getBoundingClientRect(), br = b.getBoundingClientRect(); return (br.left < kr.left - 1 || br.right > kr.right + 1 || b.scrollWidth > b.clientWidth + 1) ? b.textContent : null; }).filter(Boolean), heading: (document.querySelector('[data-fc-heading],[data-acc-heading]') || {}).textContent, ox: document.documentElement.scrollWidth - innerWidth, calls: [...new Set(window.__calls)].slice(0, 40) }));
  console.log(JSON.stringify({ tab, go: !!go, info, errors: errors.slice(0, 5) }));
  await b.close();
})();
