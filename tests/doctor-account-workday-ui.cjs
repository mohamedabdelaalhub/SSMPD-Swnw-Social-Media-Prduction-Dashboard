// «حساب الطبيب» by work day (owner 2026-12-07 «نفّذ شكل يوم الشغل»): Playwright (Chromium) on tests/doctor-account-workday-fixture.html —
// the REAL reception-doctor-payout.js + CSS, server mocked as after mig 20261207740000. Roles: RECEPTION and ACCOUNTANT; 1280 and 390;
// deviceScaleFactor 1. Checks: no horizontal scroll, ✕ visible and closes, the selector buttons switch the work day (detail with
// work_from / work_to), the after-midnight warning, the payouts' shift line, «اصرف حالات يوم فات» (reception ticks a past case → request
// keeps it), the case name link (#1260), latin digits, no page errors. DOC_QA=1 also saves the owner screenshots (deviceScaleFactor 2).
const assert = require('node:assert/strict'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs');
const URL0 = 'file://' + path.resolve('tests/doctor-account-workday-fixture.html');
(async () => {
  const browser = await chromium.launch();
  try {
    for (const role of ['reception', 'accountant']) for (const width of [1280, 390]) {
      const page = await browser.newPage({ viewport: { width, height: width < 500 ? 844 : 900 }, deviceScaleFactor: 1 }), errors = [];
      page.on('pageerror', e => errors.push(e.message)); page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
      await page.goto(URL0 + '?role=' + role); await page.waitForSelector('[data-dp-review]');
      const tag = role + '@' + width;
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth), 0, 'no horizontal scroll ' + tag);
      const x = page.locator('.dp-x'); assert(await x.isVisible(), '✕ visible ' + tag);
      const xb = await x.boundingBox(); assert(xb.x >= 0 && xb.x + xb.width <= width, '✕ inside the screen ' + tag);
      assert.equal(await page.locator('.dp-details tbody tr:not(.dp-wd-row) [data-dp-mid]').first().textContent(), 'الحالة دي اتعملت 12:35 ص — محسوبة على يوم 5 ديسمبر (وردية زينة)');
      assert.equal(await page.locator('.dp-list li').nth(1).locator('[data-dp-mid]').textContent(), 'اتصرف 1:30 ص — محسوب على يوم 4 ديسمبر (وردية محمود)');
      assert(await page.locator('.dp-details [data-case-open][data-case-no="5117"]').isVisible(), 'case name link ' + tag);
      // selector
      await page.locator('[data-dp-wd-mode="yesterday"]').click(); await page.waitForFunction(() => /\(2 حالة\)/.test(document.querySelector('.dp-details summary').textContent));
      let last = await page.evaluate(() => window.__wd.calls.filter(c => c[1] === 'detail').pop()[2]);
      assert.deepEqual([last.work_from, last.work_to], ['2026-12-04', '2026-12-04'], 'yesterday ' + tag);
      await page.locator('[data-dp-wd-from]').fill('2026-12-04'); await page.locator('[data-dp-wd-to]').fill('2026-12-05'); await page.locator('[data-dp-wd-to]').dispatchEvent('change');
      await page.waitForFunction(() => /\(6 حالة\)/.test(document.querySelector('.dp-details summary').textContent));
      await page.locator('[data-dp-wd-mode="today"]').click(); await page.waitForFunction(() => /\(4 حالة\)/.test(document.querySelector('.dp-details summary').textContent));
      last = await page.evaluate(() => window.__wd.calls.filter(c => c[1] === 'detail').pop()[2]);
      assert.deepEqual([last.work_from, last.work_to], ['2026-12-05', '2026-12-05'], 'today ' + tag);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth), 0, 'no horizontal scroll after the switch ' + tag);
      assert(!/[٠-٩]/.test(await page.locator('[data-dp-modal]').innerText()), 'latin digits ' + tag);
      if (role === 'reception') {
        await page.locator('[data-dp-past-case][data-dp-case="p1"] [data-dp-tick]').check();
        await page.waitForFunction(() => /1,930/.test(document.querySelector('[data-dp-request]').textContent));
        await page.locator('[data-dp-request]').click(); await page.waitForFunction(() => window.__wd.calls.some(c => c[1] === 'request'));
        const req = await page.evaluate(() => window.__wd.calls.find(c => c[1] === 'request')[2]);
        assert.deepEqual(req.remove, ['p2'], 'request keeps the ticked past case ' + tag); assert.match(req.note, /صرف يوم الشغل 5 ديسمبر/);
        await page.waitForFunction(() => /معلّق/.test(document.querySelector('.dp-total small').textContent));
      }
      await x.click(); assert.equal(await page.locator('[data-dp-modal]').count(), 0, '✕ closes ' + tag);
      assert.deepEqual(errors, [], tag);
      await page.close();
    }
    if (process.env.DOC_QA) for (const [width, name] of [[1280, 'desktop'], [390, 'mobile']]) {
      const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: 2 });
      await page.goto(URL0 + '?role=reception'); await page.waitForSelector('[data-dp-review]');
      await page.addStyleTag({ content: '.dp-backdrop{position:static;min-height:100vh}.dp-modal{max-height:none;overflow:visible}.dp-modal>header{position:static}' });
      await page.locator('[data-dp-past-case][data-dp-case="p1"] [data-dp-tick]').check();
      await page.screenshot({ path: 'docs/ui-references/mockups/doctor-account-work-day-built-' + name + '.png', fullPage: true }); await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS doctor account by work day (Playwright, reception + accountant, 1280 + 390): no horizontal scroll, ✕ visible and closes, «يوم الشغل» selector (today / yesterday / range), after-midnight warning, payout shift line, case-name link, «اصرف حالات يوم فات» → request keeps the ticked case, latin digits, no page errors.');
})().catch(e => { console.error(e); process.exit(1); });
