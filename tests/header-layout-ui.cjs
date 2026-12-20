// ci:fast
// Top header (owner 2026-12-20 «ابني الهيدر», mockup docs/ui-references/mockups/2026-12-20-header/). The real shell + the modules that
// fill the bar (tests/helpers/header-shell.cjs) + assets/js/header-layout.js, at 1440 / 1024 / 390, as super_admin (orange health,
// 3 approvals, 2 handovers) and as reception (no counts):
//  - no sideways scroll, no two controls on top of each other, no text cut with «…» (title, search, branch, «للاعتماد»);
//  - the bell carries ONE count; «للاعتماد N» and «تسليمات N» are their own buttons (hidden at 0);
//  - every visible icon has a tooltip; on phones every row-2 icon has its label under it;
//  - every old action is still reachable and does its job: back, search («/» too), للاعتماد, تسليمات, رسائل الفريق, the bell,
//    the branch menu, and in the avatar menu: وضع التجربة, طلب تعديل, مساعدة الداشبورد, ابعت شكر, اللغة, تشخيص النظام, خروج;
//  - Esc and a click outside close the menu (rule 10).
// SHOTS=1 writes docs/ui-references/mockups/2026-12-20-header/built-*.png (before = the header on main, after = this one).
const path = require('path'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs');
const { openHeader, ROOT } = require('./helpers/header-shell.cjs');
const SHOTS = !!process.env.SHOTS, OUT = path.join(ROOT, 'docs/ui-references/mockups/2026-12-20-header');
const innerWidthOf = w => w;
const hit = (a, b) => a && b && a.x < b.x + b.width - 1 && b.x < a.x + a.width - 1 && a.y < b.y + b.height - 1 && b.y < a.y + a.height - 1;
const ROW = ['#back-nav-btn', '.topbar > .brand', '.global-search', '.hx-appr', '.hx-hand', '#sc-msg-btn', '.hx-bell', '#br-top', '#br-top .br-top-btn', '#system-diagnostics-toggle', '.topbar > .header-account', '#user-menu-btn'];

async function layout(page, tag, width) {
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), tag + ' no sideways scroll');
  const boxes = [];
  for (const sel of ROW) { const l = page.locator(sel).first(); if (await l.count() && await l.isVisible()) boxes.push([sel, await l.boundingBox()]); }
  for (let i = 0; i < boxes.length; i++) for (let j = i + 1; j < boxes.length; j++) if (!(boxes[i][0] === '#br-top' && boxes[j][0] === '#br-top .br-top-btn')) assert.equal(hit(boxes[i][1], boxes[j][1]), false, `${tag} ${boxes[i][0]} overlaps ${boxes[j][0]}`);
  const cut = await page.evaluate(() => [...document.querySelectorAll('.topbar .brand-section, .topbar .gs-label, .topbar .br-top-btn span, .topbar .hx-word, .topbar .header-account-copy b')]
    .filter(e => e.offsetParent && e.clientWidth > 2 && (e.scrollWidth > e.clientWidth + 1)).map(e => e.className || e.id));   // a 1px screen-reader copy is not «cut»
  assert.deepEqual(cut, [], tag + ' nothing cut with «…»');
  // ONE count on the bell
  const counts = await page.evaluate(() => [...document.querySelectorAll('.hx-bell #notif-badge, .hx-bell .apb-bell, .hx-bell .hib-bell')].filter(e => e.offsetParent).length);
  assert.equal(counts, 1, tag + ' one count on the bell');
  // a tooltip on every visible control
  const bare = await page.evaluate(() => [...document.querySelectorAll('.topbar button, .topbar [role=button]')].filter(e => e.offsetParent && !e.closest('#global-search-panel,.br-menu'))
    .filter(e => !(e.getAttribute('title') || '').trim() && !(e.getAttribute('aria-label') || '').trim()).map(e => e.id || e.className));
  assert.deepEqual(bare, [], tag + ' every control has a tooltip');
  if (width <= 860) {
    const labels = await page.evaluate(() => [...document.querySelectorAll('.topbar [data-hx-label]')].filter(e => e.offsetParent).map(e => [e.getAttribute('data-hx-label'), getComputedStyle(e, '::after').content]));
    for (const [l, c] of labels) assert.equal(c, JSON.stringify(l), tag + ' label under ' + l);
    assert(labels.length >= 4, tag + ' row-2 labels');
    // the labels under the icons never touch each other (measured with a copy of each label's text in the same font)
    const lb = await page.evaluate(() => [...document.querySelectorAll('.topbar [data-hx-label]')].filter(e => e.offsetParent).map(e => { const r = e.getBoundingClientRect(), cs = getComputedStyle(e, '::after'), s = document.createElement('span');
      s.textContent = e.getAttribute('data-hx-label'); s.style.cssText = 'position:fixed;visibility:hidden;white-space:nowrap;font:' + cs.font; document.body.appendChild(s); const wd = s.getBoundingClientRect().width; s.remove();
      const c = r.left + r.width / 2; return [c - wd / 2, c + wd / 2]; }).sort((a, b) => a[0] - b[0]));
    for (let i = 1; i < lb.length; i++) assert(lb[i][0] >= lb[i - 1][1] + 2, tag + ' labels apart');
    assert(lb[0][0] >= 0 && lb[lb.length - 1][1] <= innerWidthOf(width), tag + ' labels inside the screen');
    const t = await page.locator('.topbar .brand-section').boundingBox(), um = await page.locator('#user-menu-btn').boundingBox(), s = await page.locator('.global-search').boundingBox();
    assert(Math.abs((t.y + t.height / 2) - (um.y + um.height / 2)) < 20, tag + ' avatar in row 1');
    assert(s.y > t.y + t.height - 2, tag + ' search in row 2');
  } else {
    assert.equal(await page.locator('.global-search').evaluate(e => getComputedStyle(e.querySelector('.gs-label')).display !== 'none'), true, tag + ' wide labelled search');
  }
}

(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [1440, 1024, 390, 360]) for (const role of ['super_admin', 'reception']) {
      const staff = role === 'reception', tag = `${width}/${role}`;
      const { page, errors } = await openHeader(browser, width, { role, health: 'orange', approvals: staff ? 0 : 3, handovers: staff ? 0 : 2 });
      await layout(page, tag, width);
      assert.equal(await page.locator('.hx-appr').isVisible(), !staff, tag + ' «للاعتماد» only with requests');
      assert.equal(await page.locator('.hx-hand').isVisible(), !staff, tag + ' «تسليمات» only with handovers');
      for (const sel of ['.practice-toggle', '#modreq-btn', '#dashboard-help-toggle']) assert.equal(await page.locator(sel).isVisible(), false, tag + ' moved: ' + sel);
      if (!staff) {
        assert.equal((await page.locator('.hx-appr .hx-n').innerText()).trim(), '3');
        assert.match(await page.locator('.hx-appr').getAttribute('title'), /طلبات مستنية موافقتك \(3\)/);
        assert.equal((await page.locator('.hx-hand .hx-n').innerText()).trim(), '2');
        // «تشخيص النظام»: its own small indicator next to the avatar (main chat 2026-12-20), not merged into «للاعتماد»
        const dg = page.locator('#system-diagnostics-toggle');
        assert.equal(await dg.isVisible(), true, tag + ' «تشخيص النظام» indicator visible');
        assert.match(await dg.getAttribute('title'), /3 تنبيه/, tag + ' indicator tooltip with the count');
        assert.equal(await dg.evaluate(e => getComputedStyle(e, '::before').backgroundColor), 'rgb(241, 90, 34)', tag + ' orange dot');
        if (width >= 1200) assert.equal(await dg.evaluate(e => getComputedStyle(e, '::after').content), '"تشخيص النظام"', tag + ' labelled');
        const ax = (await dg.boundingBox()), av = await page.locator(width <= 860 ? '#user-menu-btn' : '.topbar > .header-account').boundingBox();
        assert(Math.abs((ax.x + ax.width) - av.x) < 20 || Math.abs(ax.x - (av.x + av.width)) < 20, tag + ' next to the avatar');
        assert.equal(await page.locator('#user-menu-btn .hcount').isVisible(), false, tag + ' no second copy on the avatar');
        const d0 = await page.evaluate(() => __clicks.diag || 0); await dg.click(); assert.equal(await page.evaluate(() => __clicks.diag || 0), d0 + 1, tag + ' indicator opens «تشخيص النظام»');
      } else assert.equal(await page.locator('#system-diagnostics-toggle').isVisible(), false, tag + ' staff never see the indicator');
      if (SHOTS && !staff && width !== 360) {
        await page.screenshot({ path: path.join(OUT, `built-after-${width}.png`), clip: { x: 0, y: 0, width, height: width <= 860 ? 150 : 80 } });
        const old = await openHeader(browser, width, { role, health: 'orange', layout: false, scale: 1 });
        await old.page.screenshot({ path: path.join(OUT, `built-before-${width}.png`), clip: { x: 0, y: 0, width, height: width <= 860 ? 150 : 100 } });
        await old.page.close();
      }

      // every action, as this role
      const clicks = () => page.evaluate(() => Object.assign({}, window.__clicks));
      const did = async (k, fn) => { const b = (await clicks())[k] || 0; await fn(); await page.waitForTimeout(60); assert.equal(((await clicks())[k] || 0) - b, 1, tag + ' → ' + k); };
      await did('back', () => page.locator('#back-nav-btn').click());
      await page.locator('#global-search-toggle').click();
      assert.equal(await page.locator('#global-search-panel').isVisible(), true, tag + ' search opens');
      await page.locator('#global-search-close').click();
      assert.equal(await page.locator('#global-search-panel').isVisible(), false, tag + ' search ✕');
      await page.mouse.click(5, 500); await page.keyboard.press('/');
      assert.equal(await page.locator('#global-search-panel').isVisible(), true, tag + ' «/» opens the search');
      await page.keyboard.press('Escape');
      if (!staff) {
        await did('approvals', () => page.locator('.hx-appr').click());
        await did('handover', () => page.locator('.hx-hand').click());
      }
      await did('chat', () => page.locator('#sc-msg-btn').click());
      await did('bell', () => page.locator('#notif-bell-btn').click());
      await page.evaluate(() => { document.getElementById('notif-panel').hidden = true; });
      await page.locator('#br-top [data-br-top]').click();
      assert.equal(await page.locator('#br-top .br-menu').isVisible(), true, tag + ' branch menu opens');
      await page.locator('#br-top [data-br-top]').click();
      assert.equal(await page.locator('#br-top .br-menu').count(), 0, tag + ' branch menu closes');

      // the avatar menu: Esc and a click outside close it
      const menu = page.locator('#user-dropdown');
      await page.locator('#user-menu-btn').click(); assert.equal(await menu.isVisible(), true, tag + ' menu opens');
      await page.waitForTimeout(80); assert.equal(await page.locator('#user-menu-btn').getAttribute('aria-expanded'), 'true', tag + ' aria-expanded');
      await page.keyboard.press('Escape'); assert.equal(await menu.isVisible(), false, tag + ' Esc closes the menu');
      await page.locator('#user-menu-btn').click(); assert.equal(await menu.isVisible(), true);
      await page.mouse.click(width / 2, 600); assert.equal(await menu.isVisible(), false, tag + ' outside click closes the menu');
      if (SHOTS && !staff && width !== 1024) { await page.locator('#user-menu-btn').click(); await page.waitForTimeout(80); await page.screenshot({ path: path.join(OUT, `built-menu-${width}.png`), clip: { x: 0, y: 0, width, height: 520 } }); await page.keyboard.press('Escape'); }
      const row = async (sel, k, text, stays) => {
        await page.locator('#user-menu-btn').click();
        const r = page.locator('#user-dropdown ' + sel); assert.equal(await r.isVisible(), true, tag + ' menu has ' + sel);
        if (text) assert.match(await r.innerText(), text);
        await did(k, () => r.click());
        if (!stays) assert.equal(await menu.isVisible(), false, tag + ' the menu closes after ' + k);
      };
      await row('.hx-row-practice', 'practice', /ادخل وضع التجربة/);
      assert.equal((await clicks())['rpc:clinic_reception_training'] >= 1, true, tag + ' practice asks the server (clinic_reception_training)');
      await row('.hx-row-modreq', 'modreq', /طلب تعديل/);
      await page.evaluate(() => document.querySelectorAll('.mr-pop,[data-mr-pop],dialog[open]').forEach(e => { if (e.close) e.close(); e.remove(); }));
      await row('#hdr-help-row', 'help', /مساعدة الداشبورد/);
      await row('#hdr-kudos-row', 'kudos', /ابعت شكر لزميل/);
      await page.locator('#user-menu-btn').click();
      await did('lang', () => page.locator('#hdr-lang-row .hdr-lang-label').click());
      await page.keyboard.press('Escape');
      await page.locator('#user-menu-btn').click();
      const order = await page.evaluate(() => { const r = s => document.querySelector('#user-dropdown ' + s).getBoundingClientRect().top; return [r('.hx-row-practice'), r('.hx-row-modreq'), r('#hdr-help-row'), r('.ud-items'), r('#logout-btn-dropdown')]; });
      for (let i = 1; i < order.length; i++) assert(order[i] > order[i - 1], tag + ' menu order: practice, طلب تعديل, help … then the rest, then خروج');
      await page.keyboard.press('Escape');
      await row('#logout-btn-dropdown', 'logout', /خروج/, true);   // the real one signs out and reloads the page
      await page.keyboard.press('Escape');
      // «تشخيص النظام» (the old orange «!») → connection-test.html
      await page.locator('#user-menu-btn').click();
      assert.match(await page.locator('#user-dropdown .ud-diag').innerText(), staff ? /تشخيص النظام[\s\S]*اختبار الاتصال/ : /تشخيص النظام[\s\S]*3 تنبيه/);
      await Promise.all([page.waitForURL('**/connection-test.html'), page.locator('#user-dropdown .ud-diag').click()]);
      assert.equal(await page.locator('#diag').innerText(), 'diagnostics', tag + ' «تشخيص النظام» opens the diagnostics page');
      assert.deepEqual(errors, [], tag + ' no page errors');
      await page.close();
    }
    console.log('PASS top header (super_admin + reception @1440/1024/390/360): one row (two on phones, labelled), no overlap / sideways scroll / «…», ONE count on the bell, «للاعتماد N» + «تسليمات N» buttons, a tooltip on every control, every old action reachable (back, search + «/», للاعتماد, تسليمات, رسائل, bell, branch, وضع التجربة, طلب تعديل, مساعدة, شكر, اللغة, تشخيص النظام, خروج), Esc / outside click close the menu');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
