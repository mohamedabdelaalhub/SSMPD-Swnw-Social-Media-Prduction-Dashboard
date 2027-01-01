// The laboratory and radiology screens in the REAL page (index.html) with the REAL migrations behind them (PGlite, one connection), at the width asked for.
// open(browser, width, db, {active}) → {page, $, dlg, press, chip, fill, check, calls, errors}; check(name) = no side scroll, nothing cut, 44px targets, ✕ left and back right, no blue; SHOTS saves PNGs.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { SONO, ZM } = require('./lab-rad-db.cjs');
const ROOT = path.resolve(__dirname, '..', '..'), SHOTS = process.env.SHOTS;
const MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
async function open(browser, width, db, o = {}) {
  const ctx = await browser.newContext({ viewport: { width, height: 860 }, deviceScaleFactor: SHOTS ? 2 : 1, timezoneId: 'America/New_York' }), page = await ctx.newPage(), errors = [], calls = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route(/^https?:\/\/(?!app\.test)/, r => /supabase-js/.test(r.request().url()) ? r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }) : r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }));
  await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(ROOT, u); return fs.existsSync(f) ? r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }) : r.fulfill({ status: 404, body: '' }); });
  let chain = Promise.resolve();
  await page.exposeFunction('__labrad', (n, a) => { calls.push(n); return (chain = chain.then(() => db.rpc(n, a)).then(data => ({ data, error: null }), e => ({ data: null, error: { code: e.code, message: e.message } }))); });
  await page.addInitScript(o => {
    const ME = { id: 'admin-1', user_id: 'user-1', email: 'a@b.c', name: 'موظف تجريبي', role: o.role, active: true, created_at: new Date().toISOString() };
    const mine = [{ id: o.SONO, name_ar: 'الفرع الرئيسي', kind: 'branch', is_default: true }, { id: o.ZM, name_ar: 'زمزم', kind: 'branch', is_default: false }]; let active = o.active;
    const ctxOf = () => ({ branches: mine, active_branch_id: active, can_switch: true, sees_all: true, can_report: false, company: {} });
    function q(t) { const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
    new MutationObserver(() => document.querySelectorAll('.usage-notice').forEach(e => e.remove())).observe(document, { childList: true, subtree: true }); window.print = () => {};
    window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signOut: () => Promise.resolve({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
      rpc: (n, a) => { if (/^lab_rad/.test(n)) return window.__labrad(n, a || {}); if (n === 'set_active_branch') active = a.p_branch || null;
        return Promise.resolve({ data: n === 'branches_context' || n === 'set_active_branch' ? ctxOf() : n === 'list_admins_basic' ? [ME] : n === 'app_toasts_feed' ? { bookings: [], decisions: [] } : [], error: null }); },
      storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
  }, { SONO, ZM, active: o.active === null ? null : o.active || ZM, role: o.role || 'nursing' });
  await page.goto('https://app.test/'); await page.waitForSelector('#view-container', { timeout: 30000 }); await page.addStyleTag({ content: '.usage-notice{display:none!important}' });
  await page.waitForFunction(() => window.SSMPDBranchScope && window.SSMPDBranches && window.SSMPDBranches.context()); await page.waitForTimeout(500);
  const $ = (s, x) => page.locator(s, x), dlg = $('.lrd dialog'), txt = async s => (await $(s).innerText()).replace(/\s+/g, ' ').trim();
  const go = async (area, tab) => { await page.waitForFunction(() => window.SSMPDBranchScope.labs().length); await page.evaluate(() => window.SSMPDGotoTab('lab_radiology')); await $(`.lrd [data-a="area"][data-id="${area}"]`).click(); await page.waitForFunction(() => document.querySelector('.lrd .calm-hero, .lrd .calm-card:not([data-setup-mode]), .lrd [role=alert]')); if (tab) { await $('.lrd .tabs button', { hasText: tab }).click(); await page.waitForFunction(t => { const b = document.querySelector('.lrd .tabs [aria-pressed=true]'); return b && b.textContent.includes(t) && !document.querySelector('.lrd [role=status]'); }, tab); await page.waitForTimeout(100); } };
  const press = n => dlg.locator('button', { hasText: n }).first().click(), chip = (t, g) => dlg.locator((g ? `[data-ch="${g}"]` : '.ch') + ' button', { hasText: t }).first().click(), fill = (f, v) => dlg.locator(`[data-f="${f}"]`).fill(v), inRow = (p, b) => $('.lrd .rw', { hasText: p }).first().locator('button', { hasText: b }).click();
  const back = () => dlg.locator('[data-a="x"]').first().click();
  const closed = () => page.waitForFunction(() => !document.querySelector('.lrd dialog').open), err = async re => { await dlg.locator('[data-err]:not([hidden])').waitFor(); assert.match(await dlg.locator('[data-err]').innerText(), re); };
  const check = async name => {
    await page.waitForTimeout(250); const W = width + ' ' + name;
    const r = await page.evaluate(() => { const bad = [], vw = document.documentElement.clientWidth, box = document.querySelector('.lrd dialog[open]') || document.querySelector('.lrd [data-body]'), B = window.SSMPDBranchScope;
      box.querySelectorAll('*').forEach(e => { const x = e.getBoundingClientRect(); if (!x.width || !e.getClientRects().length) return; if (!e.closest('.tabs') && (x.left < -1 || x.right > vw + 1)) bad.push('out ' + e.tagName + ' ' + e.textContent.slice(0, 20)); if (['BUTTON', 'B', 'H3', 'H4', 'H2'].includes(e.tagName) && e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).display !== 'inline') bad.push('cut ' + e.textContent.slice(0, 24));
        if (e.type !== 'file' && (e.tagName === 'BUTTON' || e.tagName === 'INPUT' || e.tagName === 'SELECT') && (x.height < 43.5 || x.width < 43.5)) bad.push('small ' + e.outerHTML.slice(0, 60)); const c = getComputedStyle(e); if (B.isBlue(c.color) || B.isBlue(c.backgroundColor)) bad.push('blue ' + e.textContent.slice(0, 20)); });
      const head = document.querySelector('.lrd dialog[open] .calm-dlg-h') || document.querySelector('.lrd .calm-top'), hb = [...head.querySelectorAll('button')], back = hb.find(b => /رجوع/.test(b.getAttribute('aria-label'))), x = hb.find(b => /إغلاق/.test(b.getAttribute('aria-label')));
      if (!(back && x && back.getBoundingClientRect().x > x.getBoundingClientRect().x)) bad.push('back right, ✕ left');
      if (box.querySelectorAll('.calm-btn.primary').length > 1) bad.push('more than one filled button'); if (/undefined|null|NaN|\[object/.test(box.innerText)) bad.push('raw word ' + box.innerText.match(/.{0,20}(undefined|null|NaN|\[object).{0,10}/)[0]);
      return { side: document.documentElement.scrollWidth > innerWidth + 1, bad: [...new Set(bad)] }; });
    assert.deepEqual(r, { side: false, bad: [] }, W);
    if (SHOTS) { fs.mkdirSync(SHOTS, { recursive: true }); const op = await dlg.evaluate(e => e.open); await page.evaluate(() => { window.scrollTo(0, 0); document.querySelectorAll('[class*=toast]').forEach(t => { if (!t.contains(document.querySelector('.lrd'))) t.style.display = 'none'; }); });
      if (op) { const h = await dlg.evaluate(e => e.scrollHeight); await page.setViewportSize({ width, height: Math.min(2400, Math.max(860, Math.ceil(h / 0.86))) }); await page.waitForTimeout(150); }
      await page.screenshot({ path: path.join(SHOTS, name + '-' + width + '.png'), fullPage: !op }); await page.setViewportSize({ width, height: 860 }); }
  };
  return { page, ctx, errors, calls, $, dlg, txt, go, press, chip, fill, inRow, closed, back, err, check };
}
module.exports = { open, SHOTS };
