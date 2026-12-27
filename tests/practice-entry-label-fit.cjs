// ci:fast
// «ادخل وضع التجربة» (owner 2026-12-18 via main 10): the practice-mode ENTRY button reads as an action, not a status, and still fits
// the real header (index.html + all CSS) at 360 / 390 / 1440 — one line, inside the screen, no page overflow, phone header height kept (164).
// Since the new top header (owner 2026-12-20 «ابني الهيدر», header-layout.js) the entry is the first row of the avatar menu; the original
// button stays in the page, hidden, and the row clicks it.
// Sample admin only. SHOTS=dir writes the header screenshots.
const fs = require('fs'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs'), boot = require('./helpers/reception.cjs');
const ROOT = path.resolve(__dirname, '..'), OUT = process.env.SHOTS || '';
const MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
(async () => {
  if (OUT) fs.mkdirSync(OUT, { recursive: true });
  const { rpc } = await boot(); const W = await rpc('clinic_reception_bootstrap');
  const b = await chromium.launch({ args: ['--no-sandbox'] }); const report = [];
  for (const width of [390, 360, 1440]) {
    const phone = width < 500;
    const ctx = await b.newContext({ viewport: { width, height: phone ? 844 : 900 }, isMobile: phone, hasTouch: phone, deviceScaleFactor: 2, timezoneId: 'Africa/Cairo' });
    const page = await ctx.newPage(), errors = [], calls = []; page.on('pageerror', e => errors.push(e.message + ' @ ' + String(e.stack).split('\n').slice(1,4).join(' / ')));
    await page.exposeFunction('pgRpc', async (n, a) => { calls.push(n + (a && a.p_action ? ':' + a.p_action : ''));
      if (n === 'clinic_reception_training') return { workspace_id: W, training: true, reset: a.p_action === 'reset' };
      if (/^clinic_reception_(snapshot|command|workspaces|bootstrap)$/.test(n)) return rpc(n, a); return n === 'list_admins_basic' ? null : {}; });
    await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(ROOT, u);
      if (!fs.existsSync(f)) return r.fulfill({ status: 404, body: '' }); r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }); });
    await page.route(/^https?:\/\/(?!app\.test)/, r => { if (/supabase-js/.test(r.request().url())) return r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }); r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }); });
    await page.addInitScript(() => {
      const ME = { id: 'admin-1', user_id: 'user-1', email: 'a@b.c', name: 'محمد عبدالعال', role: 'super_admin', active: true, created_at: new Date().toISOString() };
      function q(t) { const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
      window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signInWithPassword: () => Promise.resolve({ data: {}, error: null }), signOut: () => Promise.resolve({}), onAuthStateChange: () => {} },
        rpc: (n, a) => pgRpc(n, a).then(d => ({ data: d === null && n === 'list_admins_basic' ? [ME] : d, error: null }), e => ({ data: null, error: { message: e.message } })),
        storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
    });
    await page.goto('https://app.test/'); await page.waitForSelector('#view-container', { timeout: 30000 });
    await page.addStyleTag({ content: '.usage-notice{display:none!important}*{animation:none!important;transition:none!important}' }); await page.waitForTimeout(1200);
    await page.click('#user-menu-btn'); await page.waitForTimeout(150);
    const m = await page.evaluate(() => { const t = document.querySelector('.topbar'), b = document.querySelector('#user-dropdown .hx-row-practice'), o = document.querySelector('[data-practice-toggle]'); const r = b && b.getBoundingClientRect(), tr = t.getBoundingClientRect();
      return { btn: b && b.querySelector('.hx-row-t').textContent, origHidden: !!o && !o.offsetParent, btnH: r && Math.round(r.height), btnW: r && Math.round(r.width), topH: Math.round(tr.height), overflow: document.documentElement.scrollWidth > innerWidth, btnInside: r && r.left >= 0 && r.right <= innerWidth,
        lines: b && b.querySelector('.hx-row-t').getClientRects().length }; });
    console.log(width, JSON.stringify(m));
    if (m.btn !== 'ادخل وضع التجربة' || !m.origHidden || m.overflow || !m.btnInside || m.btnH > 48 || m.lines !== 1 || m.btnW < 90 || (width < 500 && m.topH > 170)) throw new Error('practice entry button does not fit at ' + width + ': ' + JSON.stringify(m));
    if (errors.length) throw new Error(errors.join(' | '));
    if (process.env.SHOTS) await page.screenshot({ path: OUT + '/' + (process.env.TAG || 'after') + '-' + width + '.png', clip: { x: 0, y: 0, width, height: 420 } });
    await ctx.close(); }
  await b.close(); console.log('PASS practice entry «ادخل وضع التجربة» (first row of the avatar menu): one line, inside the screen, no overflow, header height kept (360 / 390 / 1440)'); })().catch(e => { console.error(e); process.exit(1); });
