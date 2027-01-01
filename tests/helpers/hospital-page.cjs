// The hospital support screens in the REAL page (index.html, every script and stylesheet) with the REAL migrations behind it (hospital-db.cjs: PGlite, invented people, a clock).
// open(browser, width, db, { role, active, tab, first: the selector to wait for, rpc: other functions answered by the database, inpatient: true = the bed board's functions too, tables: { name: rows } answered by from() }) → { page, dlg, press, chip, fill, shot … }. The account is the one db.me(n) chose; as(n) changes it and opens the tab again.
// check(name): no sideways scroll, nothing cut or outside, no blue, every button at least 44px, one filled button per layer. SHOTS=<folder> saves pictures (scale 2).
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { chromium } = require('./page-playwright.cjs'), { SONO, ZM } = require('./hospital-db.cjs');
const ROOT = path.resolve(__dirname, '..', '..'), SHOTS = process.env.SHOTS;
const MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
const launch = () => chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, args: ['--no-sandbox'] });
async function open(browser, width, db, o = {}) {
  const ctx = await browser.newContext({ viewport: { width, height: 860 }, deviceScaleFactor: SHOTS ? 2 : 1, timezoneId: 'America/New_York' }), page = await ctx.newPage(), errors = [], calls = [], W = width + ' ';
  page.on('pageerror', e => errors.push(e.message));
  await page.route(/^https?:\/\/(?!app\.test)/, r => /supabase-js/.test(r.request().url()) ? r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }) : r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }));
  await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(ROOT, u); return fs.existsSync(f) ? r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }) : r.fulfill({ status: 404, body: '' }); });
  let chain = Promise.resolve();                                               // one connection: one call at a time
  await page.exposeFunction('__hospital', (n, a) => { calls.push(n); return o.missing ? { data: null, error: { code: 'PGRST202', message: 'Could not find the function' } } : (chain = chain.then(() => db.rpc(n, a)).then(data => ({ data, error: null }), e => ({ data: null, error: { code: e.code, message: e.message } }))); });
  await page.addInitScript(o => {
    const ME = { id: 'admin-1', user_id: 'user-1', email: 'a@b.c', name: 'موظف تجريبي', role: o.role, active: true, created_at: new Date().toISOString() };
    const mine = [{ id: o.SONO, name_ar: 'الفرع الرئيسي', kind: 'branch', is_default: true }, { id: o.ZM, name_ar: 'زمزم', kind: 'branch', is_default: false }]; let active = o.active;
    const ctxOf = () => ({ branches: mine, active_branch_id: active, can_switch: true, sees_all: true, can_report: false, company: {} });
    function q(t) { const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : o.tables[t] || []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
    localStorage.setItem('ssmpd_usage_notice_v1_admin-1', 'x'); window.print = () => { window.__printed = (window.__printed || 0) + 1; };
    window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signOut: () => Promise.resolve({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
      rpc: (n, a) => { if (/^hospital_/.test(n) || o.rpc && new RegExp(o.rpc).test(n) || o.inpatient && /^inpatient_/.test(n)) return window.__hospital(n, a || {}); if (n === 'set_active_branch') active = a.p_branch || null;
        return Promise.resolve({ data: n === 'branches_context' || n === 'set_active_branch' ? ctxOf() : n === 'list_admins_basic' ? [ME] : n === 'app_toasts_feed' ? { bookings: [], decisions: [] } : [], error: null }); },
      storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
  }, { SONO, ZM, active: o.active === undefined ? ZM : o.active, role: o.role || 'reception', rpc: o.rpc || '', inpatient: !!o.inpatient, tables: o.tables || {} });
  async function start() {
    await page.goto('https://app.test/'); await page.waitForSelector('#view-container', { timeout: 30000 }); await page.addStyleTag({ content: '.usage-notice{display:none!important}' });
    await page.waitForFunction(() => window.SSMPDBranchScope && window.SSMPDBranches && window.SSMPDBranches.context()); if (o.stay) return;
    const tab = o.tab || 'hospital_support'; await page.waitForFunction(t => window.SSMPDBranchScope.tabAllowed(t), tab, { timeout: 10000 }); await page.waitForTimeout(250); await page.evaluate(t => window.SSMPDGotoTab(t), tab); await page.waitForSelector(o.first || '.hsp .calm-top');
  }
  await start();
  const $ = (s, x) => page.locator(s, x), dlg = $('.hsp dialog'), txt = async s => (await $(s).first().innerText()).replace(/\s+/g, ' ').trim();
  const P = {
    page, ctx, errors, calls, $, dlg, txt, start, W,
    as: async n => { await db.me(n); await start(); },
    ready: () => page.waitForFunction(() => window.SSMPDHospital && window.SSMPDHospital.K.S && window.SSMPDHospital.K.S.b && !window.SSMPDHospital.K.S.busy),
    go: async v => { await P.ready(); await page.evaluate(v => window.SSMPDHospital.K.view(v), v); },
    press: n => dlg.locator('button', { hasText: n }).first().click(), foot: () => $('.hsp .foot .primary').click(), save: () => dlg.locator('.calm-dlg-f .primary').click(),
    chip: t => dlg.locator('.ch button', { hasText: t }).first().click(), fill: (n, v) => dlg.locator(`[data-f="${n}"]`).fill(v), pick: (n, label) => dlg.locator(`[data-f="${n}"]`).selectOption({ label }),
    row: (t, b) => $('.hsp .rw', { hasText: t }).first().locator('button', { hasText: b }).first().click(), check1: (t, b) => $('.hsp .ck', { hasText: t }).first().locator('button', { hasText: b }).first().click(),
    closed: () => page.waitForFunction(() => !document.querySelector('.hsp dialog').open && !window.SSMPDHospital.K.S.busy), err: async re => { await page.waitForFunction(() => { const e = document.querySelector('.hsp dialog [data-err]'); return e && !e.hidden; }); assert.match(await dlg.locator('[data-err]').innerText(), re); },
    picture: async name => { await dlg.locator(`[data-file="${name}"]`).setInputFiles({ name: 'x.png', mimeType: 'image/png', buffer: Buffer.from(await page.evaluate(() => { const c = document.createElement('canvas'); c.width = 320; c.height = 200; const x = c.getContext('2d'); x.fillStyle = '#ddd'; x.fillRect(0, 0, 320, 200); x.fillStyle = '#555'; x.fillRect(20, 20, 90, 110); return c.toDataURL('image/png').split(',')[1]; }), 'base64') }); await dlg.locator(`[data-ph="${name}"]`, { hasText: 'مرفقة' }).waitFor(); },
    sign: async () => { await dlg.locator('[data-pad]').scrollIntoViewIfNeeded(); const b = await dlg.locator('[data-pad]').boundingBox(); await page.mouse.move(b.x + 30, b.y + 60); await page.mouse.down(); for (let i = 1; i < 14; i++) await page.mouse.move(b.x + 30 + i * 14, b.y + 60 + (i % 2 ? -25 : 20)); await page.mouse.up(); await P.press('تم التوقيع'); },
    check: async name => {
      await page.waitForTimeout(220);
      const r = await page.evaluate(() => { const bad = [], vw = document.documentElement.clientWidth, B = window.SSMPDBranchScope, box = document.querySelector('.hsp dialog[open]') || document.querySelector('.hsp [data-body]') || document.querySelector('.hsp');
        box.querySelectorAll('*').forEach(e => { const x = e.getBoundingClientRect(); if (!x.width || !e.getClientRects().length || e.closest('.file,datalist,option')) return; if (x.left < -1 || x.right > vw + 1) bad.push('out ' + e.tagName + ' ' + e.textContent.slice(0, 20)); if (['BUTTON', 'B', 'H3', 'H4', 'H2'].includes(e.tagName) && e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).display !== 'inline') bad.push('cut ' + e.textContent.slice(0, 25)); if (e.tagName === 'BUTTON' && x.height < 43.5) bad.push('small ' + e.textContent.slice(0, 20)); const c = getComputedStyle(e); if (['color', 'backgroundColor', 'stroke'].some(p => B.isBlue(c[p]))) bad.push('blue ' + e.tagName + ' ' + e.textContent.slice(0, 20)); });
        return { side: document.documentElement.scrollWidth > innerWidth + 1, bad: [...new Set(bad)], filled: [...box.querySelectorAll('.calm-btn.primary')].filter(b => b.offsetParent).length <= 1, latin: !/[٠-٩]/.test(box.innerText) }; });
      assert.deepEqual(r, { side: false, bad: [], filled: true, latin: true }, W + name);
      if (SHOTS) { fs.mkdirSync(SHOTS, { recursive: true }); await page.evaluate(() => { window.scrollTo(0, 0); if (document.activeElement) document.activeElement.blur(); document.querySelectorAll('[class*=toast]').forEach(t => { if (!t.contains(document.querySelector('.hsp'))) t.style.display = 'none'; }); }); const on = await dlg.count() && await dlg.evaluate(e => e.open), h = on ? await dlg.evaluate(e => e.scrollHeight) : 0; if (on) { await page.setViewportSize({ width, height: Math.max(860, Math.ceil(h / 0.88) + 40) }); await page.waitForTimeout(150); }
        await page.screenshot({ path: path.join(SHOTS, name + '-' + width + '.png'), fullPage: !on }); await page.setViewportSize({ width, height: 860 }); }
    }
  };
  return P;
}
// both widths at once, each with its own database
const run = async (name, each) => { const browser = await launch(); try { await Promise.all([390, 1280].map(w => each(browser, w).then(() => console.log(w + ' ok')))); await browser.close(); console.log(name + ': ok'); process.exit(0); } catch (e) { console.error(e); await browser.close(); process.exit(1); } };
module.exports = { open, run };
