// لوحة مؤشرات الاستثمار على سيرفر الداشبورد (/sono-dashboard/) — REAL sono-dashboard files in Chromium, API mocked (no live calls):
//  - with the main dashboard's stored session (same default supabase-js key) the panel opens directly, no login form, no page error;
//  - «→ الداشبورد» is visible on desktop and phone and goes back to the main dashboard (rule 10);
//  - no session → the main dashboard login with ?next=/sono-dashboard/;
//  - an account not listed in the panel's admins sees the message + back link, and the shared session is NOT signed out;
//  - the AI edge function missing on the server (404) does not break the page.
// Screenshots: set SONO_SHOTS=<dir>. No CDN in the sandbox: set SUPABASE_UMD=<path to supabase-js@2 dist/umd/supabase.js>.
const fs = require('fs'), path = require('path'), http = require('http'), assert = require('node:assert/strict'); const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..'), SHOTS = process.env.SONO_SHOTS || '';
const user = { id: '11111111-1111-1111-1111-111111111111', email: 'owner@example.com', aud: 'authenticated', role: 'authenticated' };
const jwt = 'e30.' + Buffer.from(JSON.stringify({ sub: user.id, exp: 4102444800, role: 'authenticated' })).toString('base64url') + '.sig';
const session = { access_token: jwt, token_type: 'bearer', expires_in: 3600, expires_at: 4102444800, refresh_token: 'r', user };
(async () => {
  const srv = http.createServer((q, s) => { let u = decodeURIComponent(q.url.split('?')[0]); if (u.endsWith('/')) u += 'index.html';
    const f = path.join(root, u); if (!f.startsWith(root) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { s.statusCode = 404; return s.end(''); }
    if (f.endsWith('.html')) s.setHeader('content-type', 'text/html; charset=utf-8'); else if (f.endsWith('.js')) s.setHeader('content-type', 'text/javascript'); else if (f.endsWith('.css')) s.setHeader('content-type', 'text/css'); else if (f.endsWith('.svg')) s.setHeader('content-type', 'image/svg+xml');
    s.end(fs.readFileSync(f)); }).listen(0);
  await new Promise((r) => srv.on('listening', r)); const base = 'http://localhost:' + srv.address().port;
  const b = await chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, args: ['--no-sandbox'] });
  async function open(name, { seed, authorized = true, width = 1366, height = 900 }) {
    const ctx = await b.newContext({ viewport: { width, height }, deviceScaleFactor: SHOTS ? 2 : 1 }), calls = [];
    await ctx.route('https://api.swnwclinics.com/**', (r) => {
      const u = r.request().url(), acc = r.request().headers()['accept'] || ''; calls.push(r.request().method() + ' ' + u.replace('https://api.swnwclinics.com', ''));
      if (/\/auth\/v1\/logout/.test(u)) return r.fulfill({ status: 204, body: '' });
      if (/\/auth\/v1\/user/.test(u)) return r.fulfill({ json: user });
      if (/\/functions\/v1\//.test(u)) return r.fulfill({ status: 404, json: { error: 'not found' } });
      if (/\/rest\/v1\/admins/.test(u)) {
        if (!authorized) return acc.includes('pgrst.object') ? r.fulfill({ status: 406, json: { code: 'PGRST116', message: 'no rows', details: 'The result contains 0 rows' } }) : r.fulfill({ json: [] });
        const row = { id: 'a1', name: 'محمد عبدالعال', role: 'سوبر أدمن', active: true, ai_enabled: true };
        return r.fulfill({ json: acc.includes('pgrst.object') ? row : [row] });
      }
      return r.fulfill({ json: acc.includes('pgrst.object') ? null : [] });
    });
    // sandboxes without CDN access: SUPABASE_UMD=<local copy of @supabase/supabase-js@2 dist/umd/supabase.js>
    if (process.env.SUPABASE_UMD) await ctx.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/**', (r) => r.fulfill({ contentType: 'text/javascript', body: fs.readFileSync(process.env.SUPABASE_UMD, 'utf8') }));
    // the main dashboard page itself is not under test here: answer it with a stub so the redirect target is observable
    await ctx.route(base + '/?next=**', (r) => r.fulfill({ contentType: 'text/html', body: '<!doctype html><title>main</title>main dashboard login' }));
    const p = await ctx.newPage(), errors = []; p.on('pageerror', (e) => errors.push(e.message));
    if (seed) await p.addInitScript((s) => { try { if (!sessionStorage.getItem('seeded')) { localStorage.setItem('sb-api-auth-token', s); sessionStorage.setItem('seeded', '1'); } } catch (e) {} }, JSON.stringify(session));
    await p.goto(base + '/sono-dashboard/'); await p.waitForTimeout(3500);
    if (SHOTS) await p.screenshot({ path: path.join(SHOTS, name + '.png') });
    return { ctx, p, errors, calls };
  }
  try {
    for (const width of [1366, 390]) {
      const { ctx, p, errors } = await open(width > 500 ? 'with-session' : 'with-session-phone', { seed: true, width, height: width > 500 ? 900 : 844 });
      assert.equal(await p.locator('#app').isVisible(), true, width + ': panel opens with the dashboard session');
      assert.equal(await p.locator('#landing').isVisible(), false, 'no login screen');
      assert.match(await p.textContent('#who'), /محمد عبدالعال/);
      const back = p.locator('#btnBackDash'); assert.equal(await back.isVisible(), true, '«→ الداشبورد» visible');
      const bb = await back.boundingBox(); assert.ok(bb.x + bb.width <= width + 1, 'back button inside the viewport');
      assert.deepEqual(errors, [], 'no page error');
      if (width > 500) { await back.click(); await p.waitForTimeout(800); assert.equal(new URL(p.url()).pathname, '/', 'back goes to the main dashboard'); }
      await ctx.close();
    }
    { const { ctx, p } = await open('no-session', { seed: false });
      const u = new URL(p.url()); assert.equal(u.pathname, '/'); assert.equal(u.searchParams.get('next'), '/sono-dashboard/', 'no session → dashboard login, then back here');
      await ctx.close(); }
    { const { ctx, p, calls } = await open('not-authorized', { seed: true, authorized: false });
      assert.equal(await p.locator('#landing').isVisible(), true);
      assert.match(await p.textContent('#authErr'), /غير مُدرَج/, 'message shown');
      assert.equal(await p.locator('#loginForm').isVisible(), false, 'no second login form here');
      assert.equal(await p.locator('#backDashLanding').isVisible(), true, 'back link on the message screen');
      assert.ok(!calls.some((c) => /\/auth\/v1\/logout/.test(c)), 'shared session not signed out');
      assert.ok(await p.evaluate(() => !!localStorage.getItem('sb-api-auth-token')), 'dashboard session kept');
      await ctx.close(); }
    console.log('PASS sono-dashboard on the server: shared session, back button, login redirect, unauthorized message, AI 404 harmless');
  } finally { await b.close(); srv.close(); }
})().catch((e) => { console.error(e); process.exit(1); });
