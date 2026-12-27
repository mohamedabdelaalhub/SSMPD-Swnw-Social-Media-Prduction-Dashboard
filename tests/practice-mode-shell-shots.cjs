// Not a CI test — in-shell screenshots of «وضع التجربة» (owner rule 2026-12-13): the real dashboard (index.html, every real script and
// stylesheet, header, sidebar) at 1440 / 1024 / 390, signed in as super admin; the reception RPCs run on PGlite (helpers/reception.cjs,
// a trial workspace standing for the training space), everything else on an empty fake. Presses «تجربة» → banner + reception; then
// «🧹 تنظيف نظام التجربة كله» (typed «امسح») and «✕ اخرج من التجربة»; prints what it saw. usage: node tests/practice-mode-shell-shots.cjs <outDir>
const fs = require('fs'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs'), boot = require('./helpers/reception.cjs');
const ROOT = path.resolve(__dirname, '..'), OUT = process.argv[2] || '/tmp/practice-shots';
const MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
(async () => {
  fs.mkdirSync(OUT, { recursive: true });
  const { rpc } = await boot(); const W = await rpc('clinic_reception_bootstrap');
  const b = await chromium.launch({ args: ['--no-sandbox'] }); const report = [];
  for (const width of [1440, 1024, 390]) {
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
    // since the new top header (owner 2026-12-20, header-layout.js) the entry is the first row of the avatar menu; it clicks the original button
    await page.locator('[data-practice-toggle]').waitFor({ state: 'attached', timeout: 10000 });
    await page.screenshot({ path: `${OUT}/0-header-${width}.png` });
    await page.locator('#user-menu-btn').click(); const btn = page.locator('#user-dropdown .hx-row-practice'); await btn.waitFor({ timeout: 10000 });
    await btn.click(); await page.waitForSelector('[data-practice-banner]'); await page.waitForSelector('[data-rx-section],.rx-tl-week', { timeout: 15000 });
    await page.waitForTimeout(600); const g = page.locator('[data-guide-skip]'); if (await g.count() && await g.first().isVisible()) await g.first().click(); await page.waitForTimeout(400);
    await page.screenshot({ path: `${OUT}/1-practice-${width}.png` });
    if (width === 1440) fs.writeFileSync(path.join(ROOT, '.practice-layout.html'), (await page.content()).replace(/(href|src)="(assets\/[^"?]+)\?[^"]*"/g, '$1="$2"').replace(/<script[\s\S]*?<\/script>/g, ''));
    const seen = await page.evaluate(() => ({ banner: !!document.querySelector('[data-practice-banner]'), bannerVisible: !!document.querySelector('[data-practice-banner]').getBoundingClientRect().height,
      hidden: ['#tabs-bar', '#notif-bell-btn', '#global-search-toggle', '#menu-toggle-btn', '[data-practice-toggle]'].filter(s => { const e = document.querySelector(s); return !e || getComputedStyle(e).display === 'none'; }),
      ox: document.documentElement.scrollWidth - innerWidth, view: document.getElementById('view-container').getAttribute('data-practice-view') }));
    const rs = page.locator('[data-practice-reset]'); await rs.click(); await page.locator('[data-practice-dlg-word]').fill('امسح');
    await page.screenshot({ path: `${OUT}/2-reset-confirm-${width}.png` }); await page.locator('[data-practice-dlg-yes]').click();
    await page.waitForFunction(() => /اتنضف نظام التجربة/.test((document.querySelector('[data-practice-msg]') || {}).textContent || ''));
    await page.locator('[data-practice-exit]').click(); await page.waitForTimeout(2500);
    const after = await page.evaluate(() => ({ banner: !!document.querySelector('[data-practice-banner]'), practiceOn: document.body.classList.contains('practice-on') }));
    report.push({ width, seen, after, calls: [...new Set(calls)].filter(c => /training/.test(c)), errors: errors.slice(0, 5) });
    await ctx.close();
  }
  console.log(JSON.stringify(report, null, 1)); await b.close();
})().catch(e => { console.error(e); process.exit(1); });
