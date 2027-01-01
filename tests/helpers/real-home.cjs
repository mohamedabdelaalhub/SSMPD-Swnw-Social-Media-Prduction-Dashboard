// The REAL dashboard (index.html with every script and stylesheet) on «الرئيسية الشخصية», signed in as super admin, with an empty fake
// server, plus a fixture the owner saw live (2026-12-20): 1 request waiting for approval (SSMPDReviewInbox → approvals-banner.js) and
// 77 notifications on the bell. opts: { width, approvals (default 1), notif (default '77'), role, name, recent: [tab keys for «الأكثر استخدامًا»],
// serve: async (name, args) => { data, error } or null — a stand-in server (or a real database, helpers/questions-db.cjs) that answers before the fake }
const fs = require('fs'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..');
const MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png', '.webp': 'image/webp', '.jpg': 'image/jpeg' };
async function openRealHome(browser, opts = {}) {
  const width = opts.width || 390, phone = width < 500;
  const ctx = await browser.newContext({ viewport: { width, height: phone ? 844 : 900 }, isMobile: phone, hasTouch: phone, deviceScaleFactor: opts.scale || 2, timezoneId: 'Africa/Cairo' });
  const page = await ctx.newPage(), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(ROOT, u);
    if (!fs.existsSync(f)) return r.fulfill({ status: 404, body: '' }); r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }); });
  await page.route(/^https?:\/\/(?!app\.test)/, r => { if (/supabase-js/.test(r.request().url())) return r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }); r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }); });
  if (opts.serve) await page.exposeFunction('__serve', opts.serve);
  await page.addInitScript(([role, name]) => {
    const ME = { id: 'admin-1', user_id: 'user-1', email: 'a@b.c', name: name || 'محمد عبدالعال', role, active: true, created_at: new Date().toISOString() };
    function q(t) { const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
    window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signInWithPassword: () => Promise.resolve({ data: {}, error: null }), signOut: () => Promise.resolve({}), onAuthStateChange: () => {} },
      rpc: (n, args) => (window.__serve ? window.__serve(n, args || {}) : Promise.resolve(null)).then(v => v || { data: n === 'list_admins_basic' ? [ME] : n === 'branches_context' ? { can_switch: true, active_branch_id: 1, branches: [{ id: 1, name_ar: 'الفرع الرئيسي - حدائق الأهرام' }, { id: 2, name_ar: 'زمزم' }] } : null, error: null }),
      storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
  }, [opts.role || 'super_admin', opts.name || '']);
  if (opts.recent) await page.addInitScript(list => { try { localStorage.setItem('ssmpd_nav_recent_admin-1', JSON.stringify(list)); } catch (e) {} }, opts.recent);   // «الأكثر استخدامًا»
  await page.goto('https://app.test/'); await page.waitForSelector('#view-container', { timeout: 30000 });
  await page.addStyleTag({ content: '.usage-notice{display:none!important}*{animation:none!important;transition:none!important}' });
  await page.waitForTimeout(1200);
  await page.evaluate(o => {
    const R = window.SSMPDReviewInbox;
    if (R && o.approvals) { const list = Array.from({ length: o.approvals }, (_, i) => ({ id: 'r' + i, source: 'fin_request', kind: 'expense', title: 'طلب صرف', at: new Date(Date.now() - 3600e3).toISOString() }));
      R.eligible = () => true; R.requests = () => list; R.actionable = () => true; }
    const g = document.getElementById('notif-badge'), b = document.getElementById('notif-bell-btn');
    if (b) b.hidden = false; if (g && o.notif) { g.hidden = false; g.textContent = o.notif; }
    if (window.SSMPDApprovalsBanner) window.SSMPDApprovalsBanner.tick();
  }, { approvals: opts.approvals == null ? 1 : opts.approvals, notif: opts.notif == null ? '77' : String(opts.notif) });
  await page.waitForTimeout(1800);
  const g = page.locator('[data-guide-skip]'); if (await g.count() && await g.first().isVisible()) { await g.first().click(); await page.waitForTimeout(300); }
  return { page, ctx, errors };
}
module.exports = { openRealHome, ROOT };
