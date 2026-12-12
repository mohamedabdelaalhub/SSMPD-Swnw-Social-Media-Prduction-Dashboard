// ci:fast
// Mobile header — option B (owner 2026-12-08: «ب بس حط لاين خفيف تحت سطر السكشن»). The real shell (app.js renderShell + ui-titles +
// navigation-ui + back-nav + system-diagnostics-launcher) with every stylesheet of index.html in order (+ mobile-header-b.css):
//  - phones 360/390/430: row 1 = back + the full section title (2 lines max) and a light line under it; row 2 = search pill, bell, user menu;
//    the title never touches a header control; no sideways scroll; the standalone health circle is hidden;
//  - super_admin: a health dot on the user menu (green / orange+count / red+count); reception: no dot;
//  - the user menu starts with «تشخيص النظام» (same openDiagnostics → connection-test.html) for both roles;
//  - search and notifications still open; desktop 1280 header pixel-identical to main.
// SHOTS=1 writes docs/ui-references/mockups/mobile-header-built-*.png.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { execFileSync } = require('child_process');
const { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..'), SHOTS = !!process.env.SHOTS, OUT = path.join(ROOT, 'docs/ui-references/mockups');
const TITLES = ['خدمات العيادات الخارجية', 'خزينة الاستقبال والحجوزات'];
function cssList() {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const list = [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
  if (!list.includes('assets/css/mobile-header-b.css')) list.splice(list.indexOf('assets/css/contract-marketing.css') + 1, 0, 'assets/css/mobile-header-b.css');
  return list;
}
let mainLauncher = null;
try { mainLauncher = execFileSync('git', ['show', 'origin/main:assets/js/system-diagnostics-launcher.js'], { cwd: ROOT, encoding: 'utf8' }); } catch (_) {}
async function open(browser, width, opts) {
  const page = await browser.newPage({ viewport: { width, height: 860 }, deviceScaleFactor: SHOTS ? 2 : 1 }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('https://hdr.test/**', r => {
    const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>' });
    if (u.pathname === '/connection-test.html') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><p id="diag">diagnostics</p>' });
    const f = path.join(ROOT, u.pathname);
    if (fs.existsSync(f)) return r.fulfill({ path: f });
    return r.fulfill({ status: 404, body: '' });
  });
  await page.goto('https://hdr.test/');
  const css = cssList().filter(c => opts.newCss !== false || c !== 'assets/css/mobile-header-b.css');
  for (const c of css) await page.addStyleTag({ url: '/' + c });
  const errs = opts.health === 'red' ? [{ severity: 'red' }, { severity: 'orange' }] : opts.health === 'orange' ? [{ severity: 'orange' }, { severity: 'orange' }, { severity: 'orange' }] : [];
  await page.addScriptTag({ content: `localStorage.setItem('swnw_system_errors_v1',${JSON.stringify(JSON.stringify(errs.map(e => Object.assign({ ts: new Date().toISOString() }, e))))});
    window.SSMPDAuth={currentAdmin:{id:'me',name:'محمد عبدالعال',role:${JSON.stringify(opts.role)},active:true}};window.SSMPD_CONFIG={centerName:'سونو'};
    window.SSMPDPersonalHome={render:el=>el.innerHTML='<p>صفحة</p>',mountNotifications:()=>{var b=document.getElementById('notif-bell-btn');b.hidden=false;var g=document.getElementById('notif-badge');g.hidden=false;g.textContent='+80';b.onclick=function(){document.getElementById('notif-panel').hidden=false;};}};
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},searchContentItems:async()=>[],listLeads:async()=>({leads:[]}),listPatientsArchive:async()=>({patients:[]})};` });
  for (const f of ['roles', 'i18n-dictionary', 'i18n', 'ui-titles']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  let app = fs.readFileSync(path.join(ROOT, 'assets/js/app.js'), 'utf8');
  app = app.slice(0, app.indexOf('  // ---------- تشغيل ----------')) + 'window.__header={shell:renderShell};})();';
  await page.addScriptTag({ content: app });
  await page.evaluate(() => __header.shell());
  await page.evaluate(t => { const b = document.getElementById('brand-section-name'); b.innerHTML = '<span class="brand-center">مركز عيادات سونو التخصصية</span><span class="brand-section">' + t + '</span>'; }, opts.title || TITLES[0]);
  for (const f of ['navigation-ui', 'back-nav']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  if (opts.oldLauncher && mainLauncher) await page.addScriptTag({ content: mainLauncher }); else await page.addScriptTag({ path: path.join(ROOT, 'assets/js/system-diagnostics-launcher.js') });
  await page.waitForSelector('#system-diagnostics-toggle', { state: 'attached' });
  await page.evaluate(() => { if (window.SSMPDBackNav) { SSMPDBackNav.record('home'); SSMPDBackNav.record('reception_services'); } const b = document.getElementById('back-nav-btn'); if (b) b.disabled = false; });
  await page.waitForTimeout(120);
  return { page, errors };
}
const box = (page, sel) => page.locator(sel).first().boundingBox();
const hit = (a, b) => a && b && a.x < b.x + b.width - 0.5 && b.x < a.x + a.width - 0.5 && a.y < b.y + b.height - 0.5 && b.y < a.y + a.height - 0.5;
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [360, 390, 430]) for (const [ti, title] of TITLES.entries()) for (const health of ['green', 'orange', 'red', 'staff']) {
      if (health !== 'green' && ti === 1 && width !== 390) continue;
      const role = health === 'staff' ? 'reception' : 'super_admin';
      const { page, errors } = await open(browser, width, { role, title, health: health === 'staff' ? 'green' : health });
      const tag = `${width}/${role}/${health}/t${ti + 1}`;
      // the standalone circle is hidden on phones; nothing scrolls sideways
      assert.equal(await page.locator('#system-diagnostics-toggle').isVisible(), false, tag + ' circle hidden');
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), tag + ' no sideways scroll');
      // title: fully visible (no clipping) and never under a control
      const t = await box(page, '#brand-section-name .brand-section');
      const clip = await page.locator('#brand-section-name .brand-section').evaluate(e => e.scrollHeight > e.clientHeight + 1 || e.scrollWidth > e.clientWidth + 1);
      assert.equal(clip, false, tag + ' title not clipped');
      assert.equal((await page.locator('#brand-section-name .brand-section').innerText()).trim(), title);
      for (const sel of ['#back-nav-btn', '#global-search-toggle', '#notif-bell-btn', '#notif-badge', '#user-menu-btn', '.user-menu-icon .hcount']) {
        if (!(await page.locator(sel).count()) || !(await page.locator(sel).first().isVisible())) continue;
        assert.equal(hit(t, await box(page, sel)), false, tag + ' title vs ' + sel);
      }
      // the back arrow is on the right of row 1; search / bell / menu are in row 2 under the line
      const back = await box(page, '#back-nav-btn'), search = await box(page, '#global-search-toggle'), bell = await box(page, '#notif-bell-btn'), um = await box(page, '#user-menu-btn');
      assert(back.x > t.x, tag + ' back arrow at the far right');
      const line = await page.locator('.topbar').evaluate(e => { const s = getComputedStyle(e, '::before'); return { h: s.height, bg: s.backgroundColor, content: s.content }; });
      assert.equal(line.content, '""', tag + ' divider exists'); assert.equal(line.h, '1px', tag + ' divider is 1px');
      const rowTop = Math.max(t.y + t.height, back.y + back.height);
      for (const [n, b] of [['search', search], ['bell', bell], ['menu', um]]) assert(b.y >= rowTop - 1, tag + ' ' + n + ' in row 2');
      assert.equal(hit(search, bell) || hit(search, um) || hit(bell, um), false, tag + ' row 2 controls apart');
      assert.match((await page.locator('#global-search-toggle .gs-label').innerText()).trim(), /ابحث في الأقسام/, tag + ' labelled search pill');
      // health dot per role
      const dot = await page.locator('#user-menu-btn').getAttribute('data-health');
      if (role === 'reception') assert.equal(dot, null, tag + ' no dot for staff');
      else {
        assert.equal(dot, health, tag + ' dot colour');
        const cnt = page.locator('#user-menu-btn .hcount');
        if (health === 'green') assert.equal(await cnt.count(), 0); else assert.equal((await cnt.innerText()).trim(), health === 'red' ? '2' : '3');
      }
      if (SHOTS && (health === 'green' || health === 'red' || health === 'staff')) {
        const name = health === 'green' ? `${width}-t${ti + 1}` : health === 'red' ? `${width}-red` : `${width}-reception`;
        await page.screenshot({ path: path.join(OUT, 'mobile-header-built-' + name + '.png'), clip: { x: 0, y: 0, width, height: 200 } });
      }
      if (width === 390 && ti === 0 && (health === 'green' || health === 'staff')) {
        // search opens (its own ✕), notifications open, the user menu starts with «تشخيص النظام» → connection-test.html
        await page.locator('#global-search-toggle').click();
        assert.equal(await page.locator('#global-search-panel').isVisible(), true, tag + ' search opens');
        await page.locator('#global-search-close').click();
        assert.equal(await page.locator('#global-search-panel').isVisible(), false);
        await page.locator('#notif-bell-btn').click();
        assert.equal(await page.locator('#notif-panel').isHidden(), false, tag + ' notifications open');
        await page.evaluate(() => { document.getElementById('notif-panel').hidden = true; });
        await page.locator('#user-menu-btn').click();
        await page.waitForSelector('#user-dropdown.open');
        const first = await page.locator('#user-dropdown').evaluate(d => { const x = d.querySelector('.ud-diag'); const items = d.querySelector('.ud-items'); return { ok: !!x && (!items || !!(x.compareDocumentPosition(items) & Node.DOCUMENT_POSITION_FOLLOWING)), text: x && x.innerText }; });
        assert.equal(first.ok, true, tag + ' «تشخيص النظام» before the menu items');
        assert.match(first.text, role === 'reception' ? /تشخيص النظام[\s\S]*اختبار الاتصال والصلاحيات/ : /تشخيص النظام[\s\S]*النظام سليم/, tag + ' item text');
        assert.equal(await page.locator('#user-dropdown .ud-diag').isVisible(), true);
        if (SHOTS) await page.screenshot({ path: path.join(OUT, 'mobile-header-built-390-menu' + (role === 'reception' ? '-reception' : '') + '.png') });
        await Promise.all([page.waitForURL('**/connection-test.html'), page.locator('#user-dropdown .ud-diag').click()]);
        assert.equal(await page.locator('#diag').innerText(), 'diagnostics', tag + ' opens the diagnostics page');
      }
      assert.deepEqual(errors, [], tag + ' no page errors');
      await page.close();
    }
    // desktop 1280: header pixel-identical to main (old launcher, no new stylesheet) — the menu item is hidden there
    if (mainLauncher) {
      const shots = [];
      for (const [oldLauncher, newCss] of [[true, false], [false, true]]) {
        const { page, errors } = await open(browser, 1280, { role: 'super_admin', title: TITLES[0], health: 'green', oldLauncher, newCss });
        assert.equal(await page.locator('#system-diagnostics-toggle').isVisible(), true, 'desktop keeps the health circle');
        shots.push(await page.locator('.topbar').screenshot());
        if (SHOTS) await page.screenshot({ path: path.join(OUT, 'mobile-header-built-desktop-' + (oldLauncher ? 'before' : 'after') + '.png'), clip: { x: 0, y: 0, width: 1280, height: 120 } });
        if (!oldLauncher) { await page.locator('#user-menu-btn').click(); assert.equal(await page.locator('#user-dropdown .ud-diag').isVisible(), false, 'desktop menu unchanged'); }
        assert.deepEqual(errors, []); await page.close();
      }
      assert.equal(Buffer.compare(shots[0], shots[1]), 0, 'desktop header unchanged');
    }
    console.log('PASS mobile header B (super_admin green/orange/red + reception @360/390/430, two long titles): full title in row 1 never under a control, light 1px line, search/bell/menu in row 2, no sideways scroll, health circle → dot on the menu (+count), «تشخيص النظام» first in the menu → diagnostics page, search/notifications open; desktop 1280 header pixel-identical to main.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
