// «راجع هنا قبل ما تقرر» in the approval window (owner 2026-12-08): Playwright (Chromium) on tests/review-details-fixture.html — the REAL
// today-review-inbox.js + today-review-details.js + approvals-banner.js + reception-doctor-payout.js and their CSS, server mocked (FAKE data).
// Roles: FINANCIAL_MANAGER (the approver) and SUPER_ADMIN (the owner); 1280 and 390. Path: «افتح الطلبات» → «اعتماد» on «صرف من الديسك»
// (د.دينا حسني · 375 · Zeina Badr). Checks: the details show before «سبب القرار» (2 cases: file, visit, time, service, price, share,
// paid, collector), total = request, every number opens a sentence, «محجوز» opens its cases (✕ closes), the cash line, «افتح حساب الطبيب»
// opens the REAL «حساب الطبيب» as a side panel (the approval window stays visible) and its ✕ closes it, the approval ✕ is visible inside
// the screen, approve / reject call the SAME RPC, no horizontal scroll, latin digits, no page errors. ?short=1: red difference + «الاعتماد
// هيترفض» before clicking. Another type: the advance (employee, salary, open advances). RVD_SHOTS=<dir> saves the owner screenshots (×2).
const assert = require('node:assert/strict'), path = require('path'), fs = require('fs'), { chromium } = require('./helpers/page-playwright.cjs');
const URL0 = 'file://' + path.resolve(__dirname, 'review-details-fixture.html');
const SHOTS = process.env.RVD_SHOTS || '';
async function openDesk(page, approve) {
  await page.waitForFunction(() => window.SSMPDReviewInbox && window.SSMPDReviewInbox.find('desk_payout:dp1'));
  await page.evaluate(() => window.SSMPDApprovalsBanner.open());
  await page.locator('[data-apb-modal] [data-tri-do="' + (approve === false ? 'reject' : 'approve') + '"][data-tri-key="desk_payout:dp1"]').click();
  await page.waitForSelector('.tri-modal [data-rvd-total]');
}
(async () => {
  const browser = await chromium.launch();
  try {
    for (const role of ['financial_manager', 'super_admin']) for (const width of [1280, 390]) {
      const tag = role + '@' + width, errors = [];
      const ctx = await browser.newContext({ viewport: { width, height: width < 500 ? 844 : 900 }, deviceScaleFactor: SHOTS ? 2 : 1 });
      let page = await ctx.newPage(); page.on('pageerror', (e) => errors.push(e.message)); page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
      await page.goto(URL0 + '?role=' + role); await openDesk(page);
      const modal = page.locator('.tri-modal'), rvd = modal.locator('[data-rvd]');
      assert(await page.evaluate(() => { const r = document.querySelector('.tri-modal [data-rvd]'), f = document.querySelector('.tri-modal form'); return !!(r.compareDocumentPosition(f) & Node.DOCUMENT_POSITION_FOLLOWING); }), 'details before the reason ' + tag);
      assert.match(await modal.locator('h3').textContent(), /اعتماد — صرف من الديسك/);
      assert.equal(await rvd.locator('[data-rvd-line]').count(), 2, 'two cases ' + tag);
      const c1 = await rvd.locator('[data-rvd-line]').first().innerText();
      for (const s of ['RX-189', 'ملف 1234', 'زيارة 49', 'كشف جلدية', '500 ج', '250 ج', 'مدفوعة بالكامل', 'Zeina Badr']) assert(c1.includes(s), tag + ' case shows ' + s);
      assert(await rvd.locator('[data-rvd-match="1"]').isVisible(), 'total = request ' + tag);
      assert(await rvd.locator('[data-rvd-cash="ok"]').isVisible(), 'cash enough ' + tag);
      assert.match(await rvd.locator('[data-rvd-after]').innerText(), /1,665 ج/);
      await rvd.locator('[data-rvd-before] .rvd-num').click(); assert.match(await rvd.locator('[data-rvd-said]').innerText(), /كل أتعاب د.دينا حسني/);
      await rvd.locator('[data-rvd-list="held"]').click(); assert(await rvd.locator('[data-rvd-list-box="held"]').isVisible(), 'held cases ' + tag);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth), 0, 'no horizontal scroll ' + tag);
      assert.equal(await page.evaluate(() => { const b = document.querySelector('.tri-box'); return b.scrollWidth - b.clientWidth; }), 0, 'nothing wider than the window ' + tag);
      const x = modal.locator('[data-tri-x]'); assert(await x.isVisible(), '✕ visible ' + tag); const xb = await x.boundingBox(); assert(xb.x >= 0 && xb.x + xb.width <= width, '✕ inside the screen ' + tag);
      assert(!/[٠-٩]/.test(await modal.innerText()), 'latin digits ' + tag);
      if (SHOTS && role === 'financial_manager') { await rvd.locator('[data-rvd-list-box="held"] [data-rvd-list-x]').click(); await rvd.locator('[data-rvd-said]').count() && await rvd.locator('[data-rvd-before] .rvd-num').click();
        await page.locator('.tri-box').evaluate((b) => { b.scrollTop = 0; }); await page.screenshot({ path: path.join(SHOTS, 'desk-payout-' + width + '.png') });
        if (width === 390) { await page.locator('.tri-box').evaluate((b) => { b.scrollTop = b.querySelector('[data-rvd-total]').offsetTop - 60; }); await page.screenshot({ path: path.join(SHOTS, 'desk-payout-' + width + '-total.png') }); } }
      // the side panel «افتح حساب الطبيب» (the REAL «حساب الطبيب» window)
      await rvd.locator('[data-rvd-doctor]').click(); await page.waitForSelector('[data-dp-modal].rvd-side .dp-total');
      assert(await page.locator('.tri-modal.rvd-split').count() === 1, 'approval window still open ' + tag);
      const side = page.locator('[data-dp-modal].rvd-side'); assert.match(await side.locator('h2').textContent(), /حساب الطبيب — د.دينا حسني/);
      if (width >= 1100) { const a = await page.locator('.tri-box').boundingBox(), b = await side.locator('.dp-modal').boundingBox(); assert(a.x >= b.x + b.width - 1 || b.x >= a.x + a.width - 1, 'side by side ' + tag); }
      if (SHOTS && role === 'financial_manager') await page.screenshot({ path: path.join(SHOTS, 'desk-payout-side-' + width + '.png') });
      await side.locator('.dp-x').click(); await page.waitForFunction(() => !document.querySelector('[data-dp-modal]'));
      assert(await page.locator('.tri-modal:not(.rvd-split)').isVisible(), 'window back ' + tag);
      // approve → the SAME RPC
      await modal.locator('input[name=note]').fill('راجعت الحالات'); await modal.locator('button[type=submit]').click();
      await page.waitForFunction(() => window.__rvd.calls.some((c) => c[0] === 'clinic_reception_doctor_payout' && c[1] === 'approve'));
      const ap = await page.evaluate(() => window.__rvd.calls.find((c) => c[0] === 'clinic_reception_doctor_payout' && c[1] === 'approve')[2]);
      assert.deepEqual([ap.p_payload.id, ap.p_payload.note], ['dp1', 'راجعت الحالات'], 'approve payload ' + tag);
      const writes = await page.evaluate(() => window.__rvd.calls.filter((c) => !['clinic_review_inbox', 'clinic_reception_snapshot', 'clinic_finance_snapshot', 'clinic_reception_workspaces', 'clinic_reception_doctor_debts'].includes(c[0]) && !(c[0] === 'clinic_reception_doctor_payout' && ['pending_list', 'detail', 'board'].includes(c[1]))).map((c) => c[0] + ':' + c[1]));
      assert.deepEqual(writes, ['clinic_reception_doctor_payout:approve'], 'only the approve wrote ' + tag);
      await page.close();
      // reject → the SAME RPC
      page = await ctx.newPage(); page.on('pageerror', (e) => errors.push(e.message));
      await page.goto(URL0 + '?role=' + role); await openDesk(page, false);
      await page.locator('.tri-modal input[name=note]').fill('الحالة دي محتاجة مراجعة'); await page.locator('.tri-modal button[type=submit]').click();
      await page.waitForFunction(() => window.__rvd.calls.some((c) => c[0] === 'clinic_reception_doctor_payout' && c[1] === 'reject'));
      await page.close();
      // mismatch + not enough cash: said before clicking
      page = await ctx.newPage(); page.on('pageerror', (e) => errors.push(e.message));
      await page.goto(URL0 + '?role=' + role + '&short=1'); await openDesk(page);
      const red = page.locator('.tri-modal [data-rvd-match="0"]'); assert(await red.isVisible(), 'difference shown ' + tag);
      assert.equal(await red.evaluate((e) => getComputedStyle(e).color), 'rgb(208, 64, 42)', 'difference in red ' + tag);
      assert.match(await page.locator('.tri-modal [data-rvd-cash="none"]').innerText(), /الاعتماد هيترفض/);
      if (SHOTS && role === 'financial_manager' && width === 1280) { await page.locator('.tri-box').evaluate((b) => { b.scrollTop = 0; }); await page.screenshot({ path: path.join(SHOTS, 'desk-payout-short-' + width + '.png') }); }
      await page.locator('.tri-modal [data-tri-x]').click(); assert.equal(await page.locator('.tri-modal').count(), 0, '✕ closes ' + tag);
      // another type: the advance
      await page.evaluate(() => window.SSMPDApprovalsBanner.open());
      await page.locator('[data-apb-modal] [data-tri-do="approve"][data-tri-key="business:b1"]').click(); await page.waitForSelector('.tri-modal [data-rvd-employee]');
      const emp = await page.locator('.tri-modal [data-rvd-employee]').innerText();
      for (const s of ['منار', '6,000 ج', '500 ج', '1,500 ج']) assert(emp.includes(s), tag + ' advance shows ' + s);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth), 0, 'no horizontal scroll (advance) ' + tag);
      if (SHOTS && role === 'financial_manager') await page.screenshot({ path: path.join(SHOTS, 'advance-' + width + '.png') });
      await page.locator('.tri-modal [data-tri-x]').click();
      await page.close(); await ctx.close();
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      console.log('review-details-ui ' + tag + ': OK');
    }
  } finally { await browser.close(); }
  console.log('PASS review-details-ui: FM + super_admin at 1280 / 390 — details before the reason, totals (red on a difference), cash sentence, side panel with ✕, same RPCs');
})().catch((e) => { console.error(e); process.exit(1); });
