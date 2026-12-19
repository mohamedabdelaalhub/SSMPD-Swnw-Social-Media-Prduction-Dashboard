// «حساب الطبيب» — «وصل يوم … / اتنفذت يوم …» (owner 2026-12-19 «مشّيها بيوم الوصول زي الدفاتر», mig 20261219300000: arrived_day / done_day). Playwright (Chromium) on
// tests/doctor-account-workday-fixture.html?arrived=1 — the REAL reception-doctor-payout.js + CSS, server mocked. Reception and
// accountant, 1280 and 390, deviceScaleFactor 1: the line is VISIBLE (real CSS) under RX-5108's shift line only, inside the screen, no
// horizontal scroll, latin digits, ✕ visible and closes, no page errors. DOC_QA=1 also saves the owner screenshots (deviceScaleFactor 2)
// to docs/ui-references/mockups/20261219-doctor-dues-arrived/.
const assert = require('node:assert/strict'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs');
const URL0 = 'file://' + path.resolve('tests/doctor-account-workday-fixture.html') + '?arrived=1';
(async () => {
  const browser = await chromium.launch();
  try {
    for (const role of ['reception', 'accountant']) for (const width of [1280, 390]) {
      const page = await browser.newPage({ viewport: { width, height: width < 500 ? 844 : 900 }, deviceScaleFactor: 1 }), errors = [], tag = role + '@' + width;
      page.on('pageerror', e => errors.push(e.message)); page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
      await page.goto(URL0 + '&role=' + role); await page.waitForSelector('[data-dp-review]');
      await page.locator('.dp-details').evaluate(d => { d.open = true; });
      const line = page.locator('.dp-details [data-dp-arr]');
      assert.equal(await line.count(), 1, 'one line ' + tag);
      assert(await line.isVisible(), 'visible ' + tag);
      assert.equal(await line.textContent(), 'وصل يوم 5 ديسمبر / اتنفذت يوم 8 ديسمبر');
      assert.match(await line.locator('xpath=ancestor::tr').textContent(), /5108/);
      const b = await line.boundingBox(); assert(b.x >= 0 && b.x + b.width <= width, 'inside the screen ' + tag);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth), 0, 'no horizontal scroll ' + tag);
      assert(!/[٠-٩]/.test(await page.locator('[data-dp-modal]').innerText()), 'latin digits ' + tag);
      const x = page.locator('.dp-x'); assert(await x.isVisible(), '✕ visible ' + tag);
      await x.click(); assert.equal(await page.locator('[data-dp-modal]').count(), 0, '✕ closes ' + tag);
      assert.deepEqual(errors, [], tag);
      await page.close();
    }
    if (process.env.DOC_QA) for (const [width, name] of [[1280, 'desktop'], [390, 'mobile']]) {
      const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: 2 });
      await page.goto(URL0 + '&role=reception'); await page.waitForSelector('[data-dp-review]');
      await page.locator('.dp-details').evaluate(d => { d.open = true; });
      const row = page.locator('.dp-details [data-dp-arr]').locator('xpath=ancestor::tr');
      await row.evaluate(r => { r.style.outline = '3px solid #F15A22'; r.style.outlineOffset = '-3px'; });
      await page.locator('.dp-details').screenshot({ path: 'docs/ui-references/mockups/20261219-doctor-dues-arrived/doctor-dues-arrived-' + name + '.png' });
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS doctor dues «وصل يوم / اتنفذت يوم» (Playwright, reception + accountant, 1280 + 390): visible on RX-5108 only, inside the screen, no horizontal scroll, latin digits, ✕ closes, no page errors.');
})().catch(e => { console.error(e); process.exit(1); });
