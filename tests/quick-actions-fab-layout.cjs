// «⚡ إجراءات سريعة» fixed button (owner 2026-11-29): real browser at 1440 and 390 — it sits right above «✦ اسأل المساعد» (same left edge,
// no overlap), and the page's last row is fully visible above both buttons when scrolled to the bottom (nothing covered). Real CSS of
// the assistant button (assets/css/staff-assistant.css) + the real quick-actions-fab.js; a reception user; sample page only.
const { chromium } = require('./helpers/page-playwright.cjs'), path = require('path'), assert = require('node:assert/strict'), fs = require('fs');
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const width of [1440, 390]) {
      const page = await browser.newPage({ viewport: { width, height: 800 } });
      const rows = Array.from({ length: 40 }, (_, i) => '<div class="row" style="height:44px;border:1px solid #ccd;margin:4px 0">صف ' + (i + 1) + '</div>').join('');
      await page.setContent('<!doctype html><html dir="rtl"><head><style>' + fs.readFileSync('assets/css/staff-assistant.css', 'utf8') + fs.readFileSync('assets/css/floating-dock.css', 'utf8') + '</style></head><body style="margin:0;padding:16px">' + rows +
        '<div class="row" id="last" style="height:44px;border:1px solid #ccd">آخر صف</div><button class="sa-fab" data-sa-fab>✦ اسأل المساعد</button></body></html>');
      await page.evaluate(() => { window.SSMPDAuth = { currentAdmin: { id: 'r1', role: 'reception' } }; window.SSMPDReceptionDrawer = { eligible: () => true, want: () => { window.__want = 1; } }; });
      await page.addScriptTag({ path: path.resolve('assets/js/quick-actions-fab.js') }); await page.addScriptTag({ path: path.resolve('assets/js/floating-dock.js') });
      await page.waitForSelector('[data-qa-fab]', { state: 'attached' });
      await page.waitForTimeout(300);
      /* phones (≤768px, owner 2026-12-20): the shelf is folded into «الأدوات» — open its list, like the user does */
      if (width <= 768) { await page.click('[data-fd-toggle]'); await page.mouse.move(width - 5, 5); await page.waitForTimeout(200); }
      const q = await page.locator('[data-qa-fab]').boundingBox(), a = await page.locator('[data-sa-fab]').boundingBox();
      assert.ok(a.y + a.height <= q.y - 4, width + ': shelf order — the assistant button is above the quick button with a gap (dock, 2026-11-30)');
      assert.ok(Math.abs(q.x - a.x) < 1, width + ': same left edge (' + q.x + ' / ' + a.x + ')');
      await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
      const last = await page.locator('#last').boundingBox(), tg = width <= 768 ? await page.locator('[data-fd-toggle]').boundingBox() : null;
      if (tg) assert.ok(last.y + last.height <= tg.y, width + ': last row ends above «الأدوات» when scrolled to the bottom');
      else assert.ok(last.y + last.height <= Math.min(q.y, a.y), width + ': last row ends above the buttons when scrolled to the bottom (' + (last.y + last.height) + ' ≤ ' + q.y + ')');
      if (width <= 768 && (await page.getAttribute('[data-fd-toggle]', 'aria-expanded')) !== 'true') await page.click('[data-fd-toggle]');
      await page.click('[data-qa-fab]'); assert.equal(await page.evaluate(() => window.__want), 1, 'opens the «إجراءات سريعة» sheet');
      if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, 'quick-fab-' + width + '.png') });
      await page.close();
    }
    console.log('PASS quick-actions fab layout 1440/390: below «اسأل المساعد» on the shelf, same edge, no overlap, last row visible, click opens the sheet.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
