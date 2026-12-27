// ci:fast
// Owner 2026-12-23 «قرّر» did nothing: the orange bar / bell window «طلبات مستنية موافقتك» painted the cash-difference rows but never wired
// «قرّر». On the REAL index.html as super_admin at 390 and 690: from the bar, from the bell count and from «تشغيل اليوم»'s list code,
// one real click on «قرّر» opens the «فرق خزينة» sheet ON TOP, for recorded and decided cases (short and surplus). No server write.
const assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs');
const { openRealHome } = require('./helpers/real-home.cjs');
const ROWS = [
  { source: 'cash_case', id: 'c1', difference: -50, amount: 50, status: 'recorded', settle_status: null, by: 'كاشير تجربة', register: 'درج الاستقبال', at: '2026-12-22T10:00:00Z' },
  { source: 'cash_case', id: 'c2', difference: 75, amount: 75, status: 'decided', settle_status: null, by: 'كاشير تاني', register: 'درج الاستقبال', at: '2026-12-22T11:00:00Z' }];
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [390, 690]) {
      const { page, ctx, errors } = await openRealHome(browser, { width, approvals: 0, notif: '0', scale: 1 });
      await page.evaluate(rows => {
        const c = window.SSMPDDb.client, rpc = c.rpc.bind(c); window.__writes = [];
        c.rpc = (n, a) => { if (n === 'clinic_review_inbox') return Promise.resolve({ data: { visible: true, requests: rows, shifts: [], handovers: [], open_shifts: [] }, error: null }); if (/_(decide|command)$/.test(n)) window.__writes.push(n); return rpc(n, a); };
        return window.SSMPDReviewInbox.load(true);
      }, ROWS);
      const onTop = async (label, row) => {
        const sheet = page.locator('[data-tcc]');
        await sheet.waitFor({ timeout: 5000 }).catch(() => { throw new Error(`${width} ${label}: «قرّر» did nothing`); });
        const box = await sheet.locator('.tcc-box').boundingBox();
        assert.equal(await page.evaluate(([x, y]) => !!document.elementFromPoint(x, y).closest('[data-tcc]'), [box.x + box.width / 2, box.y + 30]), true, `${width} ${label}: the sheet is on top`);
        assert.match(await sheet.innerText(), new RegExp(row.by), label + ': the tapped case');
        await sheet.locator('[data-tcc-x]').click(); await sheet.waitFor({ state: 'detached' });
      };
      for (const [label, opener] of [['bar', '[data-apb-open]'], ['bell', '.hx-appr:visible, [data-apb-bell]:visible']]) {
        // the header's own «للاعتماد» button stands in for the bell count; where the header hides both, press the count itself
        await page.locator('[data-apb-bell]').waitFor({ state: 'attached' });
        const o = page.locator(opener).first();
        if (await o.isVisible()) await o.click(); else { assert.equal(label, 'bell', 'the orange bar button is visible'); await page.evaluate(() => document.querySelector('[data-apb-bell]').click()); }
        const win = page.locator('[data-apb-modal]'); await win.waitFor();
        for (const row of ROWS) { await win.locator(`[data-tri-case="cash_case:${row.id}"]`).click(); await onTop(`${label} ${row.status}`, row); }
        // «تفاصيل» still redraws this window, and «قرّر» still works after the redraw
        await win.locator('[data-tri-details]').first().click(); await win.locator('[data-tri-case]').first().click(); await onTop(label + ' after redraw', ROWS[0]);
        await win.locator('[data-apb-close]').click();
      }
      assert.deepEqual(await page.evaluate(() => window.__writes), [], 'nothing was written');
      assert.deepEqual(errors, [], width + ' no page errors');
      await ctx.close();
    }
    console.log('PASS approvals window «قرّر» @390/690 (real index.html): from the orange bar and the bell count the cash-difference sheet opens on top, also after a redraw; no write');
  } finally { await browser.close(); }
})().catch(e => { console.error(e.message || e); process.exit(1); });
