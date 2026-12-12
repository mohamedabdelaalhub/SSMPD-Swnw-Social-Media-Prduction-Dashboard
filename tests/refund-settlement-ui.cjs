// «تسوية استرداد اتدفع خلاص» + the debts card on «حساب الطبيب» (owner 2026-12-07 «نفّذ الاسترداد», mig 20261207850000): Playwright (Chromium)
// on tests/refund-settlement-fixture.html — the REAL reception-refund-settlement.js + reception-doctor-payout.js + CSS, server mocked as after
// the migration. Roles: RECEPTION (files a pocket refund, doctor pays his share), ACCOUNTANT (repays the custody, prints), FINANCIAL MANAGER
// (approves with a note); plus the doctor's account. 1280 and 390. Checks: no horizontal scroll, ✕ visible / inside the screen / closes,
// latin digits, the buttons do what they say (the mocked RPC is called with the right payload), no page errors.
// DOC_QA=1 also saves docs/ui-references/mockups/refund-settlement-built-{desktop,mobile}.png (deviceScaleFactor 2).
const assert = require('node:assert/strict'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs');
const URL0 = 'file://' + path.resolve('tests/refund-settlement-fixture.html');
async function noSideScroll(page, tag) { assert.equal(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth), 0, 'no horizontal scroll ' + tag); }
async function xOk(page, width, tag) { const x = page.locator('.dp-x').first(); assert(await x.isVisible(), '✕ visible ' + tag); const b = await x.boundingBox(); assert(b.x >= 0 && b.x + b.width <= width, '✕ inside ' + tag); return x; }
(async () => {
  const browser = await chromium.launch();
  try {
    for (const width of [1280, 390]) {
      const open = async (role, view) => {
        const page = await browser.newPage({ viewport: { width, height: width < 500 ? 844 : 900 }, deviceScaleFactor: 1 }), errors = [];
        page.on('pageerror', e => errors.push(e.message)); page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
        await page.goto(URL0 + '?role=' + role + '&view=' + view); return { page, errors };
      };
      // reception: the form end to end
      let { page, errors } = await open('reception', 'form'); let tag = 'reception form @' + width;
      await page.locator('[data-rs-q]').fill('303'); await page.waitForFunction(() => document.querySelectorAll('[data-rs-case]').length === 1);
      await page.locator('[data-rs-case="i303"]').click(); await page.waitForSelector('[data-rs-picked]');
      await page.locator('[data-rs-paid-by]').selectOption('a-sho');
      await page.locator('[data-rs-channel][value="pocket"]').check();
      await page.locator('[data-rs-date]').fill('2026-12-07'); await page.locator('[data-rs-time]').fill('20:15');
      await page.waitForSelector('[data-rs-timing="other_day"].on');
      await page.locator('[data-rs-reason="service"]').click(); await page.locator('[data-rs-reason-text]').fill('المريض اشتكى إن الكشف كان سريع ومفيش شرح');
      await page.locator('[data-rs-policy][value="doctor"]').check(); await page.waitForFunction(() => /مديونية/.test(document.querySelector('[data-rs-sum]').textContent));
      await noSideScroll(page, tag); assert(!/[٠-٩]/.test(await page.locator('[data-rs]').innerText()), 'latin digits ' + tag);
      if (process.env.DOC_QA) {
        const shot = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: 2 });
        await shot.goto(URL0 + '?role=reception&view=form'); await shot.locator('[data-rs-case="i303"]').click(); await shot.waitForSelector('[data-rs-picked]');
        await shot.locator('[data-rs-paid-by]').selectOption('a-sho'); await shot.locator('[data-rs-channel][value="pocket"]').check();
        await shot.locator('[data-rs-date]').fill('2026-12-07'); await shot.locator('[data-rs-time]').fill('20:15'); await shot.waitForSelector('[data-rs-timing="other_day"].on');
        await shot.locator('[data-rs-reason="service"]').click(); await shot.locator('[data-rs-reason-text]').fill('المريض اشتكى إن الكشف كان سريع ومفيش شرح');
        await shot.locator('[data-rs-policy][value="doctor"]').check(); await shot.waitForFunction(() => /مديونية/.test(document.querySelector('[data-rs-sum]').textContent));
        await shot.addStyleTag({ content: '.dp-backdrop{position:static;min-height:100vh}.dp-modal{max-height:none;overflow:visible}.dp-modal>header{position:static}' });
        await shot.screenshot({ path: 'docs/ui-references/mockups/refund-settlement-built-' + (width < 500 ? 'mobile' : 'desktop') + '.png', fullPage: true }); await shot.close();
      }
      await page.locator('[data-rs-send]').click(); await page.waitForSelector('[data-rs-done]');
      const filed = await page.evaluate(() => window.__rs.calls.find(c => c[1] === 'file')[2]);
      assert.deepEqual([filed.invoice_id, filed.paid_by, filed.channel, filed.fee_policy, filed.reason_kind, filed.paid_at], ['i303', 'a-sho', 'pocket', 'doctor', 'service', '2026-12-07T18:15:00.000Z'], tag);
      await page.locator('[data-rs-to-list]').click(); await page.waitForSelector('[data-rs-row]'); assert.equal(await page.locator('[data-rs-approve]').count(), 0, 'reception: no «اعتمد» ' + tag);
      await noSideScroll(page, tag + ' list');
      await (await xOk(page, width, tag)).click(); assert.equal(await page.locator('[data-rs]').count(), 0, '✕ closes ' + tag);
      assert.deepEqual(errors, [], tag); await page.close();
      // reception: the doctor's account with the debts card
      ({ page, errors } = await open('reception', 'doctor')); tag = 'doctor account @' + width;
      await page.waitForSelector('[data-rs-debts]');
      assert.equal(await page.locator('[data-rs-debt]').count(), 2);
      const color = await page.evaluate(() => getComputedStyle(document.querySelector('[data-rs-debt-total]')).color);
      assert.equal(color, 'rgb(91, 62, 150)', 'debt is violet, not the «محجوز» orange');
      await page.locator('[data-rs-debt-total]').click(); assert.equal(await page.locator('[data-rs-debt-list]').isVisible(), false);
      await page.locator('[data-rs-debt-total]').click(); assert.equal(await page.locator('[data-rs-debt-list]').isVisible(), true);
      await page.locator('[data-rs-debts] [data-case-invoice="i350"]').first().click();
      assert.equal(await page.evaluate(() => window.__rs.opened.pop().invoice), 'i350', 'the deduction opens its case ' + tag);
      await noSideScroll(page, tag); assert(!/[٠-٩]/.test(await page.locator('[data-dp-modal]').innerText()), 'latin digits ' + tag);
      if (process.env.DOC_QA) {
        await page.addStyleTag({ content: '.dp-backdrop{position:static;min-height:100vh}.dp-modal{max-height:none;overflow:visible}.dp-modal>header{position:static}' });
        await page.screenshot({ path: 'docs/ui-references/mockups/refund-settlement-built-doctor-' + (width < 500 ? 'mobile' : 'desktop') + '.png', fullPage: true });
      }
      await (await xOk(page, width, tag)).click(); assert.equal(await page.locator('[data-dp-modal]').count(), 0, '✕ closes ' + tag);
      assert.deepEqual(errors, [], tag); await page.close();
      // accountant: custody → repay → print
      ({ page, errors } = await open('accountant', 'custody')); tag = 'accountant custody @' + width;
      const row = page.locator('[data-rs-cu="seed2"]'); await row.waitFor();
      await row.locator('[data-rs-repay]').click(); await page.waitForSelector('[data-rs-print]');
      assert.deepEqual(await page.evaluate(() => window.__rs.calls.filter(c => c[1] === 'repay').pop()[2]), { id: 'seed2', method: 'cash', treasury_shift_id: 'fs-main', reference: '' });
      await page.locator('[data-rs-print]').click(); assert.match(await page.evaluate(() => window.__rs.printed), /RSC-0A1B2C3D/);
      await page.locator('[data-rs-tab="list"]').click(); await page.waitForSelector('[data-rs-row]'); assert.equal(await page.locator('[data-rs-approve]').count(), 0, 'accountant: no «اعتمد» ' + tag);
      await noSideScroll(page, tag); await (await xOk(page, width, tag)).click(); assert.deepEqual(errors, [], tag); await page.close();
      // financial manager: approve with a note
      ({ page, errors } = await open('financial_manager', 'list')); tag = 'FM list @' + width;
      const r1 = page.locator('[data-rs-row="seed1"]'); await r1.waitFor();
      await r1.locator('[data-rs-note]').fill('اتراجعت — تمام'); await r1.locator('[data-rs-approve]').click();
      await page.waitForSelector('[data-rs-row="seed1"] .rs-st.is-ok');
      assert.deepEqual(await page.evaluate(() => window.__rs.calls.find(c => c[0] === 'clinic_reception_command').slice(1)), ['request_review', { id: 'rseed1', approve: true, note: 'اتراجعت — تمام' }]);
      await noSideScroll(page, tag); await (await xOk(page, width, tag)).click(); assert.deepEqual(errors, [], tag); await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS refund settlement UI (Playwright, reception + accountant + financial manager, 1280 + 390): the form end to end (search, pick, who paid, pocket, date/time → «يوم تاني», reason, «تتحصّل من الطبيب», send → file payload), list without «اعتمد» for reception / accountant, the doctor debts card (violet, total toggles, deduction opens its case), custody repay + print, FM approve with a note; no sideways scroll, ✕ visible and closes, latin digits, no page errors.');
})().catch(e => { console.error(e); process.exit(1); });
