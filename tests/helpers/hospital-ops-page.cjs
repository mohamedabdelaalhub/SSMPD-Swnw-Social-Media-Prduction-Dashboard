// A hospital working screen in the REAL index.html with the REAL migrations behind it (PGlite, invented people, the clock set by the test). The screen is mounted the way the
// hospital tab mounts it: css + kit + its own file, then SSMPDHospOps[service].render(host, { branch, name, back, close, open }).
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { chromium } = require('./page-playwright.cjs'), { ZM, patient } = require('./hospital-db.cjs');
const ROOT = path.resolve(__dirname, '../..'), SHOTS = process.env.SHOTS;
const MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
async function open(browser, width, db, service, o = {}) {
  const ctx = await browser.newContext({ viewport: { width, height: 860 }, deviceScaleFactor: SHOTS ? 2 : 1, timezoneId: 'America/New_York' }), page = await ctx.newPage(), errors = [], calls = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route(/^https?:\/\/(?!app\.test)/, r => /supabase-js/.test(r.request().url()) ? r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }) : r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }));
  await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(ROOT, u); return fs.existsSync(f) ? r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }) : r.fulfill({ status: 404, body: '' }); });
  let chain = Promise.resolve(); const net = { down: false };
  await page.exposeFunction('__hospital', (n, a) => { calls.push([n, a && a.p_action]); if (net.down) return { data: null, error: { code: '', message: 'Failed to fetch' } };
    return (chain = chain.then(() => db.rpc(n, a)).then(data => ({ data, error: null }), e => ({ data: null, error: { code: e.code, message: e.message } }))); });
  await page.addInitScript(o => {
    const ME = { id: 'admin-1', user_id: 'user-1', email: 'a@b.c', name: 'موظف تجريبي', role: 'super_admin', active: true, created_at: new Date().toISOString() };
    try { localStorage.setItem('ssmpd_usage_notice_v1_admin-1', 'seen'); } catch (e) {}
    const mine = [{ id: o.ZM, name_ar: 'زمزم', kind: 'branch', is_default: false }], ctxOf = () => ({ branches: mine, active_branch_id: o.ZM, can_switch: true, sees_all: true, can_report: false, company: {} });
    function q(t) { const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
    window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signOut: () => Promise.resolve({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
      rpc: (n, a) => { if (/^hospital_/.test(n)) return window.__hospital(n, a); return Promise.resolve({ data: n === 'branches_context' || n === 'set_active_branch' ? ctxOf() : n === 'list_admins_basic' ? [ME] : n === 'app_toasts_feed' ? { bookings: [], decisions: [] } : [], error: null }); },
      storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
  }, { ZM });
  await page.goto('https://app.test/'); await page.waitForSelector('#view-container', { timeout: 30000 });
  await page.waitForFunction(() => window.SSMPDBranchScope && window.SSMPDBranches && window.SSMPDBranches.context()); await page.waitForTimeout(400);
  await page.evaluate(async ([s, b, view]) => { await window.SSMPDLazy.css('assets/css/hospital-ops-kit.css?v=1'); await window.SSMPDLazy.script(['assets/js/hospital-ops-kit.js?v=1', 'assets/js/hospital-' + s + '.js?v=1']);
    window.__out = []; const host = document.querySelector('#view-container'); window.SSMPDHospOps[s].render(host, { branch: b, name: 'زمزم', view, back: () => window.__out.push('back'), close: () => window.__out.push('close'), open: x => window.__out.push('open ' + x) }); }, [service, ZM, o.view || null]);
  await page.waitForFunction(() => document.querySelector('.hso [data-body]') && !document.querySelector('.hso [data-body] > p[role=status]'));
  const W = width + ' ', $ = (s, x) => page.locator(s, x), dlg = $('.hso dialog'), txt = async s => (await $(s).innerText()).replace(/\s+/g, ' ').trim();
  const T = { page, ctx, errors, calls, net, $, dlg, txt, W,
    body: () => txt('.hso [data-body]'), win: () => txt('.hso dialog'), tab: n => $('.hso .tabs button', { hasText: n }).first().click(), more: async n => { await $('.hso [data-a="more"]').click(); await dlg.locator('.menu button', { hasText: n }).click(); },
    press: n => dlg.locator('button', { hasText: n }).first().click(), foot: () => $('.hso [data-body] .foot button').click(), fill: (k, v) => dlg.locator(`[data-f="${k}"]`).fill(v), select: (k, label) => dlg.locator(`[data-f="${k}"]`).selectOption({ label }), chip: (k, t) => dlg.locator(`[data-ch="${k}"] button`, { hasText: t }).first().click(),
    err: () => dlg.locator('[data-err]').innerText(), closed: () => page.waitForFunction(() => !document.querySelector('.hso dialog').open), row: (t, b) => $('.hso [data-body] .rw', { hasText: t }).first().locator('button', { hasText: b }).click(),
    // a small real picture, chosen from the device
    pic: async k => { const b64 = await page.evaluate(() => { const c = document.createElement('canvas'); c.width = 60; c.height = 40; const g = c.getContext('2d'); g.fillStyle = '#ccd'; g.fillRect(0, 0, 60, 40); g.fillStyle = '#334'; g.fillRect(10, 10, 30, 12); return c.toDataURL('image/png').split(',')[1]; }); await dlg.locator(`[data-file="${k}"]`).setInputFiles({ name: 'صورة تجريبية.png', mimeType: 'image/png', buffer: Buffer.from(b64, 'base64') }); await dlg.locator('.hso-pic.has').first().waitFor(); },
    // what every view and window keeps: no sideways scroll, nothing cut, no blue, one filled button, targets of 44px, back on the right and ✕ on the left
    check: async name => {
      await page.waitForTimeout(250);
      const r = await page.evaluate(() => { const bad = [], vw = document.documentElement.clientWidth, B = window.SSMPDBranchScope, box = document.querySelector('.hso dialog[open]') || document.querySelector('.hso [data-body]');
        box.querySelectorAll('*').forEach(e => { const x = e.getBoundingClientRect(); if (!x.width || !e.getClientRects().length || e.matches('input[type=file]')) return; if (x.left < -1 || x.right > vw + 1) bad.push('out ' + e.tagName + ' ' + e.textContent.slice(0, 20)); if (['BUTTON', 'B', 'H3', 'H4', 'H2'].includes(e.tagName) && e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).display !== 'inline') bad.push('cut ' + e.textContent.slice(0, 25));
          const s = getComputedStyle(e); for (const k of ['color', 'backgroundColor', 'borderTopColor']) if (B.isBlue(s[k])) bad.push('blue ' + k + ' ' + e.className); });
        box.querySelectorAll('button,select,input:not([type=file]),.hso-pic').forEach(e => { const x = e.getBoundingClientRect(); if (x.height && x.height < 43.5) bad.push('small ' + e.textContent.slice(0, 20)); });
        const h = box.querySelector('.calm-top,.calm-dlg-h').querySelectorAll('.calm-icon-btn'); if (!(h[0].getBoundingClientRect().x > h[h.length - 1].getBoundingClientRect().x)) bad.push('back / close sides');
        if ([...box.querySelectorAll('.calm-btn.primary')].filter(b => b.offsetParent).length > 1) bad.push('two filled buttons'); if (/undefined|NaN|\[object|null/.test(box.innerText)) bad.push('raw ' + box.innerText.match(/.{0,15}(undefined|NaN|\[object|null)/)[0]);
        return { side: document.documentElement.scrollWidth > innerWidth + 1, bad: [...new Set(bad)] }; });
      assert.deepEqual(r, { side: false, bad: [] }, W + name);
      if (SHOTS) { fs.mkdirSync(SHOTS, { recursive: true }); await page.evaluate(() => { window.scrollTo(0, 0); document.querySelectorAll('[class*=toast]').forEach(t => { if (!t.contains(document.querySelector('.hso'))) t.style.display = 'none'; }); }); const on = await dlg.evaluate(e => e.open), h = on ? await dlg.evaluate(e => e.scrollHeight) : 0; if (on) { await page.setViewportSize({ width, height: Math.max(860, Math.ceil(h / 0.86) + 20) }); await page.waitForTimeout(120); }
        await page.screenshot({ path: path.join(SHOTS, name + '-' + width + '.png'), fullPage: !on }); await page.setViewportSize({ width, height: 860 }); }
    } };
  return T;
}
// three patients on the first beds of the ward, rooms 101 to 103, and one in room 201 of the next unit
async function patients(db, at = '2026-12-29T07:00') {
  const day = at.slice(0, 10); await db.as('owner'); await db.at(at); const b = await db.board(), beds = [b.units[0].beds[0], b.units[0].beds[1], b.units[0].beds[2], b.units[1].beds[0], b.units[1].beds[1]];
  for (const [i, x] of beds.entries()) await db.act('book', { doctor: 'د. تجريبي 1', source: 'direct', payer: 'cash', bed_id: x.id, patient_id: patient(i + 1), arrive: at, nights: 5 });
  for (const k of (await db.board()).bookings) await db.act('arrive', { id: k.id, order_reviewed: true });
  for (const [i, n] of ['101', '102', '103', '201', '202'].entries()) await db.exec(`insert into inpatient.rooms(branch_id, unit_id, name) select branch_id, unit_id, 'غرفة ${n}' from inpatient.beds where id = ${beds[i].id}; update inpatient.beds set room_id = (select max(id) from inpatient.rooms) where id = ${beds[i].id}`);
  return day;
}
const run = async (name, fn) => { const browser = await chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, args: ['--no-sandbox'] }); try { for (const width of [390, 1280]) { await fn(browser, width); console.log(width + ' ok'); } console.log(name + ': ok'); await browser.close(); process.exit(0); } catch (e) { console.error(e); await browser.close(); process.exit(1); } };
module.exports = { open, patients, run };
