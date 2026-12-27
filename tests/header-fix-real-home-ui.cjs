// ci:fast
// Header follow-up after the owner's live phone review (2026-12-20, docs/owner-decisions/01-look-and-use/2026-12-20-header-fix.md), on the
// REAL index.html (every script + stylesheet, tests/helpers/real-home.cjs): «الرئيسية الشخصية» as super admin with 1 request waiting for
// approval and 77 notifications, at 390 and 360:
//  - the big orange banner shows (approvals > 0) and the small «للاعتماد» header button is hidden;
//  - no empty header button: every visible header button has an icon (svg) of non-zero size (the live bug: an empty orange square);
//  - ☰ «القائمة» instead of the photo / person icon, no photo in the header, no lone «تشخيص النظام» dot; the menu opens with
//    «تشخيص النظام» first and closes with ✕ / Esc;
//  - the branch button uses an outline icon (no 📍 emoji);
//  - the floating circles fold into ONE «الأدوات» button: the list opens with names next to the icons, a pick does its job and closes
//    it, Esc / a tap outside close it;
//  - nothing overlaps: header controls, banner, welcome card and the «الأدوات» button.
// SHOTS=1 writes docs/ui-references/mockups/2026-12-20-header-fix/after-{390,360}.png, menu-*.png and tools-*.png.
const path = require('path'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs');
const { openRealHome, ROOT } = require('./helpers/real-home.cjs');
const SHOTS = !!process.env.SHOTS, OUT = path.join(ROOT, 'docs/ui-references/mockups/2026-12-20-header-fix');
const hit = (a, b) => a && b && a.x < b.x + b.width - 1 && b.x < a.x + a.width - 1 && a.y < b.y + b.height - 1 && b.y < a.y + a.height - 1;

(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [390, 360]) {
      const tag = String(width), { page, ctx, errors } = await openRealHome(browser, { width, scale: SHOTS ? 2 : 1 });
      if (SHOTS) await page.screenshot({ path: path.join(OUT, `after-${width}.png`) });

      // the banner is the approvals signal; the small button is hidden
      assert.equal(await page.locator('.apb-bar').first().isVisible(), true, tag + ' orange banner visible with 1 approval');
      assert.match(await page.locator('.apb-bar').first().innerText(), /1/, tag + ' banner shows the count');
      assert.equal(await page.locator('.hx-appr').isVisible(), false, tag + ' small «للاعتماد» button hidden');

      // no empty buttons in the header
      const empty = await page.evaluate(() => [...document.querySelectorAll('.topbar button, .topbar [role=button]')]
        .filter(e => e.offsetParent && !e.closest('#global-search-panel,.br-menu,#user-dropdown,#notif-panel') && getComputedStyle(e).visibility !== 'hidden')
        .filter(e => { const r = e.getBoundingClientRect(); return r.width > 20 && r.height > 20; })
        .filter(e => { const s = [...e.querySelectorAll('svg, img')].filter(i => { const r = i.getBoundingClientRect(); return r.width > 4 && r.height > 4 && getComputedStyle(i).display !== 'none' && getComputedStyle(i).visibility !== 'hidden'; });
          return !s.length && !(e.innerText || '').trim(); })
        .map(e => e.id || e.className));
      assert.deepEqual(empty, [], tag + ' every visible header button has an icon');
      for (const sel of ['#global-search-toggle', '#notif-bell-btn', '#br-top [data-br-top]', '#user-menu-btn', '#back-nav-btn']) {
        const l = page.locator(sel).first();
        if (!(await l.count()) || !(await l.isVisible())) continue;
        const sz = await l.evaluate(e => { const s = [...e.querySelectorAll('svg')].find(i => getComputedStyle(i).display !== 'none'); const r = s && s.getBoundingClientRect(); return r ? [r.width, r.height] : [0, 0]; });
        assert(sz[0] > 10 && sz[1] > 10, `${tag} ${sel} icon has a size (${sz})`);
      }
      // branch: outline icon, no 📍 emoji
      assert.doesNotMatch(await page.locator('#br-top').innerText(), /📍|🔒/, tag + ' no emoji on the branch button');
      assert.equal(await page.locator('#br-top .hx-br-ic svg').isVisible(), true, tag + ' branch outline icon');

      // ☰ instead of the photo; no lone diagnostics dot
      const um = page.locator('#user-menu-btn');
      assert.equal(await um.locator('svg.hx-burger').isVisible(), true, tag + ' ☰ icon');
      assert.match(await um.getAttribute('aria-label'), /^القائمة/, tag + ' ☰ named «القائمة»');
      assert.match(await um.getAttribute('title'), /^القائمة/, tag + ' ☰ tooltip');
      assert.equal(await page.evaluate(() => [...document.querySelectorAll('.topbar img:not(.brand img), .topbar .header-avatar, .topbar .um-user')].some(e => e.offsetParent && e.getBoundingClientRect().width > 4)), false, tag + ' no photo in the header');
      assert.equal(await page.locator('#system-diagnostics-toggle').isVisible(), false, tag + ' no lone diagnostics dot');
      assert.equal(await page.locator('.ph-welcome').first().isVisible(), true, tag + ' the welcome card (with the photo) is still there');

      // nothing overlaps
      const boxes = [];
      for (const sel of ['#back-nav-btn', '.topbar > .brand', '#user-menu-btn', '.global-search', '.hx-bell', '#br-top', '.hx-hand', '#sc-msg-btn', '.apb-bar', '.ph-welcome', '[data-fd-toggle]']) {
        const l = page.locator(sel).first(); if (await l.count() && await l.isVisible()) boxes.push([sel, await l.boundingBox()]);
      }
      assert(boxes.some(b => b[0] === '[data-fd-toggle]'), tag + ' one «الأدوات» button');
      for (let i = 0; i < boxes.length; i++) for (let j = i + 1; j < boxes.length; j++) assert.equal(hit(boxes[i][1], boxes[j][1]), false, `${tag} ${boxes[i][0]} overlaps ${boxes[j][0]}`);
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), tag + ' no sideways scroll');
      // the one floating button covers no button, link or text of the page (the live complaint: the circles covered the cards)
      const under = await page.evaluate(() => { const t = document.querySelector('[data-fd-toggle]').getBoundingClientRect();
        return [...document.querySelectorAll('#view-container button, #view-container a, #view-container h1, #view-container h2, #view-container h3, #view-container p, #view-container [role=button]')]
          .filter(e => e.offsetParent && getComputedStyle(e).visibility !== 'hidden').filter(e => { const r = e.getBoundingClientRect();
            let x0 = r.left, x1 = r.right; if (e.matches('h1,h2,h3,p')) { const g = document.createRange(); g.selectNodeContents(e); const q = g.getBoundingClientRect(); x0 = q.left; x1 = q.right; }
            return x0 < t.right - 1 && t.left < x1 - 1 && r.top < t.bottom - 1 && t.top < r.bottom - 1; })
          .map(e => e.tagName + ':' + (e.innerText || '').trim().slice(0, 30)); });
      assert.deepEqual(under, [], tag + ' «الأدوات» covers nothing on the page');

      // the floating circles: folded, ONE button on screen
      const listed = page.locator('.fd-item.fd-in-list');
      const n = await listed.count();
      assert(n >= 2, tag + ' the floating buttons are in the list (' + n + ')');
      assert.equal(await page.evaluate(() => [...document.querySelectorAll('.fd-item.fd-in-list')].every(e => getComputedStyle(e).visibility === 'hidden')), true, tag + ' folded: only «الأدوات» on screen');
      const tg = page.locator('[data-fd-toggle]');
      assert.equal(await tg.getAttribute('aria-label'), 'الأدوات');
      await tg.click(); await page.waitForTimeout(300);
      assert.equal(await tg.getAttribute('aria-expanded'), 'true', tag + ' list open');
      assert.equal(await tg.getAttribute('aria-label'), 'إغلاق الأدوات', tag + ' ✕ to close');
      const open = await page.evaluate(() => [...document.querySelectorAll('.fd-item.fd-in-list')].filter(e => getComputedStyle(e).visibility !== 'hidden').map(e => {
        const r = e.getBoundingClientRect(), a = getComputedStyle(e, '::after'); return { tip: e.getAttribute('data-fd-tip'), y: r.y, label: parseFloat(a.opacity) > 0.9 && a.content === JSON.stringify(e.getAttribute('data-fd-tip')) }; }));
      assert(open.length >= 3, tag + ' the buttons show in the open list (' + open.map(o => o.tip).join(', ') + ')');   // a button its own CSS hides (سيا under a modal backdrop) stays hidden, as before
      for (const o of open) assert.equal(o.label, true, tag + ' name next to ' + o.tip);
      const ys = open.map(o => o.y).sort((a, b) => a - b); for (let i = 1; i < ys.length; i++) assert(ys[i] - ys[i - 1] >= 46, tag + ' a vertical list, no two on top of each other');
      if (SHOTS) await page.screenshot({ path: path.join(OUT, `tools-${width}.png`) });
      await page.keyboard.press('Escape'); await page.waitForTimeout(80);
      assert.equal(await tg.getAttribute('aria-expanded'), 'false', tag + ' Esc closes the list');
      await tg.click(); await page.mouse.click(width - 30, 400); await page.waitForTimeout(80);
      assert.equal(await tg.getAttribute('aria-expanded'), 'false', tag + ' a tap outside closes the list');
      await tg.click(); await tg.click(); await page.waitForTimeout(80);
      assert.equal(await tg.getAttribute('aria-expanded'), 'false', tag + ' ✕ closes the list');
      // a pick does its job (⚡ asks for the «إجراءات سريعة» sheet) and closes the list
      await page.evaluate(() => { const D = window.SSMPDReceptionDrawer; window.__qa = 0; D.want = () => { window.__qa++; }; });   // the sheet itself has its own tests
      await tg.click(); await page.waitForTimeout(80);
      await page.locator('[data-qa-fab]').click(); await page.waitForTimeout(150);
      assert.equal(await tg.getAttribute('aria-expanded'), 'false', tag + ' picking one closes the list');
      assert.equal(await page.evaluate(() => window.__qa), 1, tag + ' ⚡ opened «إجراءات سريعة»');

      // the menu: ☰ opens it, «تشخيص النظام» first, ✕ closes it
      await um.click(); await page.waitForTimeout(150);
      const menu = page.locator('#user-dropdown');
      assert.equal(await menu.isVisible(), true, tag + ' ☰ opens the menu');
      const first = await page.evaluate(() => { const rows = [...document.querySelectorAll('#user-dropdown .ud-diag, #user-dropdown .hx-row-practice, #user-dropdown .hx-row-modreq, #user-dropdown #hdr-help-row, #user-dropdown #hdr-kudos-row, #user-dropdown #hdr-lang-row')].filter(e => e.offsetParent);
        return rows.sort((a, b) => a.getBoundingClientRect().top - b.getBoundingClientRect().top).map(e => e.className || e.id); });
      assert.match(first[0], /ud-diag/, tag + ' «تشخيص النظام» first in the menu');
      assert(first.length >= 6, tag + ' every row in the menu (' + first.join(', ') + ')');
      if (SHOTS) await page.screenshot({ path: path.join(OUT, `menu-${width}.png`) });
      await page.keyboard.press('Escape'); await page.waitForTimeout(80);
      assert.equal(await menu.isVisible(), false, tag + ' Esc closes the menu');
      assert.deepEqual(errors, [], tag + ' no page errors');
      await ctx.close();
    }
    console.log('PASS header fix on the real index.html @390/360: orange banner + small «للاعتماد» hidden, no empty header button, ☰ «القائمة» (no photo, no lone diagnostics dot, «تشخيص النظام» first in the menu), outline branch icon, floating circles folded into «الأدوات» (labelled list; Esc / outside / ✕ / a pick close it), nothing overlaps');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
