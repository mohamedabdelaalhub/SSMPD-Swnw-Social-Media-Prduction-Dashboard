// ci:fast
// Zamzam step 2 (owner 2026-12-09 «تمام كمل»): the real shell (app.js renderShell + switchTab, roles, ui-titles, navigation-ui,
// back-nav, section-icons) with every stylesheet of index.html, at 390 and 1280:
//  - super_admin and general_manager see «خدمات الإقامة الداخلية» in the user menu under «الاستقبال والمرضى», right after
//    «خدمات العيادات الخارجية» (the renamed «الاستقبال والخدمات» — same tab key reception_services);
//  - clicking it opens the placeholder: title «خدمات الإقامة الداخلية» (+ the picked branch's name), the line, the 6 coming parts as plain
//    text (no buttons, no inputs, no RPC) and only ✕, which goes back to the previous screen; no sideways scroll;
//  - reception / accountant / customer_service / nursing never see it, and the goto refuses it;
//  - the old name is gone from the menu and still finds the outpatient tab in search.
// SHOTS=1 writes docs/ui-references/mockups/zamzam-step2-*.png.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..'), SHOTS = !!process.env.SHOTS, OUT = path.join(ROOT, 'docs/ui-references/mockups');
const PARTS = ['لوحة الأسرّة', 'دخول جديد والحجز', 'ملف الحالة والحساب المفتوح', 'العمليات', 'الفاتورة وإذن الخروج', 'الموافقات والمطالبات'];
const OLD = 'الاستقبال والخدمات', NEW = 'خدمات العيادات الخارجية', IN = 'خدمات الإقامة الداخلية';
function cssList() {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  return [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
}
async function open(browser, width, role) {
  const page = await browser.newPage({ viewport: { width, height: 860 }, deviceScaleFactor: SHOTS ? 2 : 1 }), errors = [], rpc = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('https://zz.test/**', r => {
    const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>' });
    const f = path.join(ROOT, u.pathname);
    if (fs.existsSync(f)) return r.fulfill({ path: f });
    return r.fulfill({ status: 404, body: '' });
  });
  await page.goto('https://zz.test/');
  for (const c of cssList()) await page.addStyleTag({ url: '/' + c });
  await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:{id:'me',name:'موظف',role:${JSON.stringify(role)},active:true}};window.SSMPD_CONFIG={centerName:'سونو'};
    window.SSMPDPersonalHome={render:el=>el.innerHTML='<p id="zz-home">الرئيسية</p>',mountNotifications(){}};
    window.__rpc=[];window.SSMPDDb=new Proxy({subscribeTable:()=>null,unsubscribe(){}},{get(t,k){if(k in t)return t[k];return async function(){window.__rpc.push(String(k));return null;};}});` });
  for (const f of ['roles', 'i18n-dictionary', 'i18n', 'ui-titles', 'section-icons', 'inpatient-services']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  let app = fs.readFileSync(path.join(ROOT, 'assets/js/app.js'), 'utf8');
  app = app.slice(0, app.indexOf('  // ---------- تشغيل ----------')) + 'window.__t={shell:renderShell,go:switchTab};})();';
  await page.addScriptTag({ content: app });
  await page.evaluate(() => __t.shell());
  for (const f of ['navigation-ui', 'back-nav', 'search-destinations']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.evaluate(() => __t.go('home'));
  await page.waitForTimeout(150);
  return { page, errors };
}
async function menuItems(page) {
  await page.locator('#user-menu-btn').click();
  await page.waitForTimeout(150);
  return page.evaluate(() => [...document.querySelectorAll('[data-goto]')].filter(b => b.offsetParent !== null || b.closest('details')).map(b => ({ tab: b.dataset.goto, text: b.textContent.trim(), group: (b.closest('.ud-group') && b.closest('.ud-group').querySelector('summary') || {}).textContent || '' })));
}
const noSideScroll = page => page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1);
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [390, 1280]) {
      for (const role of ['super_admin', 'general_manager']) {
        const tag = width + '/' + role;
        const { page, errors } = await open(browser, width, role);
        const items = await menuItems(page);
        const tabs = items.map(i => i.tab);
        const rx = tabs.indexOf('reception_services'), ip = tabs.indexOf('inpatient_services');
        assert(rx >= 0 && ip >= 0, tag + ' both tabs in the menu');
        assert(ip > rx, tag + ' inpatient comes after outpatient');
        assert.equal(items[rx].text.replace(/\s+/g, ' ').includes(NEW), true, tag + ' renamed label: ' + items[rx].text);
        assert.equal(items.some(i => i.text.includes(OLD)), false, tag + ' old label gone from the menu');
        assert(items[ip].text.includes(IN), tag + ' new label');
        if (SHOTS && width === 390 && role === 'super_admin') {
          await page.evaluate(() => { const g = document.querySelector('[data-goto="inpatient_services"]').closest('details'); if (g) g.open = true; document.querySelector('[data-goto="inpatient_services"]').scrollIntoView({ block: 'center' }); });
          await page.screenshot({ path: path.join(OUT, 'zamzam-step2-menu-390.png') });
        }
        // click it as the real role
        await page.evaluate(() => { const g = document.querySelector('[data-goto="inpatient_services"]').closest('details'); if (g) g.open = true; });
        await page.locator('[data-goto="inpatient_services"]:visible').first().click();
        await page.waitForSelector('[data-inpatient-services]');
        const v = await page.evaluate(() => { const s = document.querySelector('[data-inpatient-services]'); return { title: s.querySelector('h2').textContent.trim(), lead: s.querySelector('.ips-lead').textContent.trim(), parts: [...s.querySelectorAll('.ips-parts li')].map(l => l.textContent.replace(/^\d+\.\s*/, '').trim()), buttons: [...s.querySelectorAll('button,a,input,select,textarea')].map(b => b.textContent.trim()), brand: (document.querySelector('#brand-section-name .brand-section') || {}).textContent }; });
        assert.equal(v.title, 'خدمات الإقامة الداخلية', tag);
        assert.equal(v.lead, 'الشاشة دي بتتجهز خطوة بخطوة. أول ما كل جزء يتعتمد هيظهر هنا.', tag);
        assert.deepEqual(v.parts, PARTS, tag + ' the 6 parts as plain text');
        assert.deepEqual(v.buttons, ['✕'], tag + ' only ✕');
        assert((v.brand || '').includes(IN), tag + ' header shows the section name: ' + v.brand);
        assert(await noSideScroll(page), tag + ' no sideways scroll');
        const close = await page.locator('[data-ips-close]').boundingBox(), title = await page.locator('.ips-title').boundingBox();
        assert(close.width >= 40 && close.height >= 40, tag + ' ✕ is tappable');
        assert(close.x + close.width <= title.x + 1 || close.x >= title.x + title.width - 1, tag + ' ✕ never covers the title');
        if (SHOTS && role === 'super_admin') await page.screenshot({ path: path.join(OUT, 'zamzam-step2-inpatient-' + width + '.png') });
        assert.deepEqual(await page.evaluate(() => window.__rpc), [], tag + ' no server call');
        await page.locator('[data-ips-close]').click();
        await page.waitForTimeout(150);
        assert.equal(await page.locator('[data-inpatient-services]').count(), 0, tag + ' ✕ closes');
        assert.equal(await page.locator('#zz-home').count(), 1, tag + ' ✕ goes back to the previous screen');
        // opened again straight (search / goto) → ✕ still lands on a real screen
        await page.evaluate(() => { __t.go('inpatient_services'); });
        await page.waitForSelector('[data-inpatient-services]');
        await page.locator('[data-ips-close]').click();
        await page.waitForTimeout(150);
        assert.equal(await page.locator('#zz-home').count(), 1, tag + ' ✕ again → home');
        // search: the old name still finds the outpatient tab, the new tab is findable
        const found = await page.evaluate(([o]) => { const S = window.SSMPDSearchDestinations;  const a = window.SSMPDAuth.currentAdmin, tabs = ['reception_services', 'inpatient_services']; return { old: S.find(o, a, tabs).map(r => r.tab || r.id), zz: S.find('زمزم', a, tabs).map(r => r.tab || r.id) }; }, [OLD]);
        { assert(found.old.includes('reception_services'), tag + ' old name still finds the outpatient tab ' + JSON.stringify(found)); assert(found.zz.includes('inpatient_services'), tag + ' «زمزم» finds the inpatient tab ' + JSON.stringify(found)); }
        assert.deepEqual(errors, [], tag + ' no page errors');
        await page.close();
      }
      for (const role of ['reception', 'accountant', 'customer_service', 'nursing', 'financial_manager']) {
        const tag = width + '/' + role;
        const { page, errors } = await open(browser, width, role);
        const items = await menuItems(page);
        assert.equal(items.some(i => i.tab === 'inpatient_services' || i.text.includes(IN)), false, tag + ' never sees the inpatient tab');
        assert.equal(items.some(i => i.text.includes(OLD)), false, tag + ' old label gone');
        await page.evaluate(() => window.SSMPDGotoTab && window.SSMPDGotoTab('inpatient_services'));
        assert.equal(await page.locator('[data-inpatient-services]').count(), 0, tag + ' goto refused');
        assert.deepEqual(errors, [], tag + ' no page errors');
        await page.close();
      }
    }
    console.log('inpatient-services-tab-ui: OK');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
