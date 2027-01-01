// ci:fast
// ☰ menu scrolls as ONE panel (owner 2026-12-20 «صلّح القايمة», docs/owner-decisions/01-look-and-use/2026-12-20-menu-scroll.md): on the
// live phone only the sections list scrolled (~1.5 rows) between a fixed top block and a fixed bottom block. On the REAL index.html
// (tests/helpers/real-home.cjs, super admin, «الأكثر استخدامًا» filled) at 390, 360 and 1440:
//  - the panel itself scrolls (scrollHeight > clientHeight) and the mouse wheel / finger reaches «خروج» at the very end;
//  - order top→bottom: profile + ✕ · «ابحث عن قسم…» · «الأكثر استخدامًا» (owner «طلع لي الأكثر استخداما فوق») · sections · تشخيص النظام · وضع التجربة · طلب تعديل ·
//    مساعدة · شكر · اللغة · خروج — nothing missing;
//  - on opening, the sections list fills at least half of the screen;
//  - ✕ stays visible and on top at the top, the middle and the bottom, and closes the menu (Esc too);
//  - on a touch phone the focus goes to ✕ when the menu opens.
// SHOTS=1 writes docs/ui-references/mockups/2026-12-20-menu-scroll/{390,360}-{top,middle,bottom}.png and 1440-{top,bottom}.png (SHOTS_DIR=<folder> to write elsewhere).
const path = require('path'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs');
const { openRealHome, ROOT } = require('./helpers/real-home.cjs');
const SHOTS = !!process.env.SHOTS, OUT = path.resolve(ROOT, process.env.SHOTS_DIR || 'docs/ui-references/mockups/2026-12-20-menu-scroll');
const ORDER = ['.nav-menu-head', '.nav-menu-search', '.nav-recent', '.ud-items', '.ud-diag', '.hx-row-practice', '.hx-row-modreq', '#hdr-help-row', '#hdr-kudos-row', '#hdr-lang-row', '#logout-btn-dropdown'];

(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [390, 360, 1440]) {
      const tag = String(width), phone = width < 500;
      const { page, ctx, errors } = await openRealHome(browser, { width, scale: SHOTS ? 2 : 1, recent: ['patients', 'booking_cash', 'reports', 'accounting'] });
      const H = page.viewportSize().height;
      await page.locator('#user-menu-btn').click(); await page.waitForTimeout(400);
      const dd = page.locator('#user-dropdown'), x = page.locator('#user-dropdown > .hx-menu-x');
      assert.equal(await dd.isVisible(), true, tag + ' ☰ opens the menu');
      const m = await dd.evaluate(e => ({ st: e.scrollTop, sh: e.scrollHeight, ch: e.clientHeight, ov: getComputedStyle(e).overflowY }));
      assert.equal(m.st, 0, tag + ' opens at the top');
      assert(m.sh > m.ch + 50 && /auto|scroll/.test(m.ov), tag + ' the whole panel scrolls ' + JSON.stringify(m));
      assert.equal(await page.locator('#user-dropdown .ud-items').evaluate(e => getComputedStyle(e).overflowY), 'visible', tag + ' the sections list is not a second scroller');

      // the order, every block present
      const tops = await page.evaluate(sel => sel.map(s => { const e = document.querySelector('#user-dropdown ' + s); return e && e.getClientRects().length ? e.getBoundingClientRect().top : null; }), ORDER);
      ORDER.forEach((s, i) => assert.notEqual(tops[i], null, tag + ' in the menu: ' + s));
      for (let i = 1; i < tops.length; i++) assert(tops[i] > tops[i - 1], `${tag} order: ${ORDER[i - 1]} before ${ORDER[i]}`);
      assert(await page.locator('#user-dropdown .nav-recent .nav-recent-btn').count() >= 2, tag + ' «الأكثر استخدامًا» tiles');

      // the sections get the room: ≥ 50% of the screen on opening
      const vis = await page.locator('#user-dropdown .ud-items').evaluate((e, h) => { const r = e.getBoundingClientRect(); return Math.max(0, Math.min(r.bottom, h) - Math.max(r.top, 0)); }, H);
      assert(vis >= H * 0.5, `${tag} sections visible ${Math.round(vis)}px ≥ 50% of ${H}`);

      // ✕ pinned: visible and on top at the top / middle / bottom
      const xOnTop = async where => {
        assert.equal(await x.isVisible(), true, `${tag} ✕ visible (${where})`);
        const b = await x.boundingBox(); assert(b.y >= 0 && b.y + b.height <= H, `${tag} ✕ inside the screen (${where})`);
        assert.equal(await page.evaluate(([cx, cy]) => !!document.elementFromPoint(cx, cy).closest('.hx-menu-x'), [b.x + b.width / 2, b.y + b.height / 2]), true, `${tag} ✕ not covered (${where})`);
      };
      if (phone) assert.equal(await page.evaluate(() => document.activeElement && document.activeElement.classList.contains('hx-menu-x')), true, tag + ' touch: focus on ✕');
      await xOnTop('top');
      if (SHOTS) await page.screenshot({ path: path.join(OUT, `${width}-top.png`) });
      if (phone) {
        await dd.evaluate(e => { e.scrollTop = (e.scrollHeight - e.clientHeight) / 2; }); await page.waitForTimeout(150);
        await xOnTop('middle');
        if (SHOTS) await page.screenshot({ path: path.join(OUT, `${width}-middle.png`) });
      }
      // a real gesture reaches «خروج»: the wheel over the sections scrolls the whole panel
      const box = await page.locator('#user-dropdown .ud-items').boundingBox();
      await page.mouse.move(box.x + box.width / 2, Math.min(box.y + 60, H - 40));
      for (let i = 0; i < 30; i++) { await page.mouse.wheel(0, 300); await page.waitForTimeout(30); }
      await page.waitForTimeout(200);
      const end = await dd.evaluate(e => e.scrollTop + e.clientHeight >= e.scrollHeight - 1);
      assert.equal(end, true, tag + ' scrolled to the very end');
      const lo = await page.locator('#logout-btn-dropdown').boundingBox();
      assert(lo.y >= 0 && lo.y + lo.height <= H + 0.5, tag + ' «خروج» fully on screen at the end');
      for (const s of ['.ud-diag', '.hx-row-practice', '#hdr-lang-row']) assert.equal(await page.locator('#user-dropdown ' + s).isVisible(), true, tag + ' reachable: ' + s);
      await xOnTop('bottom');
      if (SHOTS) await page.screenshot({ path: path.join(OUT, `${width}-bottom.png`) });
      // ✕ closes; Esc closes; it opens at the top again
      await x.click(); await page.waitForTimeout(150);
      assert.equal(await dd.isVisible(), false, tag + ' ✕ closes the menu');
      await page.locator('#user-menu-btn').click(); await page.waitForTimeout(300);
      assert.equal(await dd.evaluate(e => e.scrollTop), 0, tag + ' reopens at the top');
      await page.keyboard.press('Escape'); await page.waitForTimeout(150);
      assert.equal(await dd.isVisible(), false, tag + ' Esc closes the menu');
      assert.deepEqual(errors, [], tag + ' no page errors');
      await ctx.close();
    }
    console.log('PASS ☰ menu scrolls as one panel (real index.html @390/360/1440): profile · search · الأكثر استخدامًا · sections · account block · خروج in order, sections ≥ 50% of the screen on opening, the wheel reaches «خروج», ✕ pinned and on top at top/middle/bottom, ✕ / Esc close, touch focus on ✕');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
