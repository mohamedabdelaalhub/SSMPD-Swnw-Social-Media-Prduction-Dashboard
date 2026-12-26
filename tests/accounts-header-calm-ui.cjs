// The calm header of the «الحسابات» sections, trial on «فروق الخزينة» and «البنك والبطاقات» (accounts-header.js, docs/SWNW-CALM-STYLE.md):
//  - one back arrow, first on the right, pointing →; the section's name beside it; the old bar's menu and back still do their work;
//  - every old control is still there and works: من / إلى / عرض الفترة / آخر إقفال behind the period button, تحديث, أقسام الحسابات;
//  - the explanation is closed, and opens with every word of the old one;
//  - a period applied through the new button sends the same values as the old form (compared with a section outside the list);
//  - a failed load is said out loud while the dates are closed;
//  - a section outside the list has none of it, also after leaving a trial section.
// Real shell + real CSS + finance scripts, fake server, demo data (tests/helpers/finance-mobile-harness.cjs).
const assert = require('node:assert/strict'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs');
const H = require('./helpers/finance-mobile-harness.cjs');
const EXPLAIN = { cases: [/يعني إيه «فرق خزنة»؟/, /مفيش خصم من المرتب أوتوماتيك/, /لسه حد لازم يراجع/, /القرار اتاخد/, /مستني شخص تاني يوافق/, /مفيش حاجة مطلوبة/, /الحسابات › المراجعة والتسويات/, /مراجعة الفرق وتحديد المسؤولية/],
  bank: [/أدخل كشف البنك أو المحفظة وطابق كل سطر/, /المطابقة لا تنشئ إيرادًا أو تسوية فرق تلقائية/, /الحسابات › المراجعة والتسويات/, /مطابقة الكشوف وتسويات البطاقات/] };
const demo = () => {
  const o = SSMPDDb.financeSnapshot, r = SSMPDDb.client.rpc; window.sent = [];
  SSMPDDb.financeSnapshot = async (...a) => { sent.push(a); if (window.failNext) { window.failNext = false; throw Error('رسالة تجريبية'); }
    return Object.assign({}, await o(...a), { cash_cases: [{ id: 'A', shift_id: 'S1', register_name: 'خزينة تجريبية', cashier_name: 'موظف تجريبي', cashier_id: 'P1', difference: 100, status: 'recorded', updated_at: '2026-12-10T10:00:00Z' }],
      bank_statements: [{ id: 'b1', reference: 'STM-001', account: '1112', from_date: '2026-12-01', to_date: '2026-12-15', opening: 1000, closing: 1500, unmatched: 2, status: 'pending', created_by: 'x', rows: [] }], bank_unmatched: [], pos_settlements: [] }); };
  SSMPDDb.client.rpc = async (n, a) => n === 'clinic_finance_case_settle' && a.p_action === 'list' ? { data: [] } : r(n, a);
};
const shown = (p, s) => p.evaluate(q => [...document.querySelectorAll(q)].filter(e => e.getClientRects().length && getComputedStyle(e).visibility !== 'hidden').length, s);
const go = async (p, id) => { // same steps as a person: open the menu (whichever button is on the page), pick the section
  if (await p.evaluate(() => innerWidth <= 860)) { await p.locator('[data-ach-menu]:visible,[data-acs-open]:visible').first().click(); await p.waitForTimeout(450); }
  await p.click('[data-acs-go="' + id + '"]'); await p.waitForTimeout(700); };
const period = async (p, from, to) => { await p.fill('.fc-filters [name=from]', from); await p.fill('.fc-filters [name=to]', to); await p.click('.fc-filters button[type=submit]'); await p.waitForTimeout(400); return p.evaluate(() => sent[sent.length - 1]); };
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const width of [360, 390, 1280]) {
      const phone = width <= 860, { page, errors } = await H.open(browser, { width, height: 844, role: 'financial_manager', mobile: phone });
      for (const f of ['money-format', 'lazy-load']) await page.addScriptTag({ path: path.join(H.ROOT, 'assets/js', f + '.js') });
      await page.evaluate(() => { SSMPDBackNav.record('home'); SSMPDBackNav.record('accounting'); /* as app.js switchTab: record, then draw */ SSMPDRenderAccounting.render(document.getElementById('view-container')); }); await page.evaluate(demo);
      // outside the list: the old header, untouched; its period call is the reference
      await go(page, 'payments');
      assert.equal(await shown(page, '[data-ach]'), 0, width + ' payments: no calm header');
      assert.equal(await shown(page, '.fc-filters [name=from]'), 1); assert.equal(await shown(page, '.fc-filters [data-fc-reload]'), 1);
      const old = await page.evaluate(() => document.querySelector('.fc-workspace').innerHTML);
      const ref = await period(page, '2026-11-05', '2026-11-20');
      for (const id of ['cases', 'bank']) {
        const at = width + ' ' + id; await go(page, id);
        assert.equal(await page.getAttribute('[data-ach]', 'data-ach'), id, at + ': calm header');
        assert.equal(await page.locator('[data-fc-heading]:visible').count(), 1, at + ': one title');
        assert.equal(await page.textContent('[data-ach-period]'), '5 – 20 نوفمبر', at + ': the period stays between sections and is named');
        assert.equal(await shown(page, '.fc-filters'), 0, at + ': dates closed'); assert.equal(await shown(page, '[data-ach-panel]'), 0, at + ': explanation closed');
        assert.equal(await shown(page, '.cs-explain,.fst-how,[data-ac-back]'), 0, at + ': nothing repeated in the page');
        const arrows = await page.evaluate(() => [...document.querySelectorAll('[data-acs-back],#back-nav-btn')].filter(e => e.getClientRects().length).map(e => ({ r: e.getBoundingClientRect().right, inHead: !!e.closest('[data-ach]') })));
        assert.equal(arrows.length, 1, at + ': one back arrow');
        if (phone) {
          const box = s => page.$eval(s, e => { const b = e.getBoundingClientRect(); return { l: b.left, r: b.right, t: b.top + scrollY, h: b.height, w: b.width }; });
          const b = await box('[data-ach] [data-acs-back]'), t = await box('[data-fc-heading]'), m = await box('[data-ach-menu]');
          assert.ok(arrows[0].inHead && b.l >= t.r - 1 && t.l >= m.r - 1, at + ': arrow, name, menu from right to left'); assert.ok(b.r > width - 24, at + ': arrow at the right edge');
          for (const s of ['[data-ach] [data-acs-back]', '[data-ach-menu]', '[data-ach-period]', '[data-ach-how]', '[data-ach-reload]']) { const x = await box(s); assert.ok(x.h >= 43.5 && x.w >= 43.5, at + ' ' + s + ': big enough to press'); }
          assert.ok(t.t < 200, at + ': title near the top (' + t.t + ')');
        }
        assert.ok(await page.evaluate(() => document.scrollingElement.scrollWidth <= innerWidth), at + ': no sideways scroll');
        // the explanation, in full
        await page.click('[data-ach-how]'); const words = await page.innerText('[data-ach-panel]'); for (const re of EXPLAIN[id]) assert.match(words, re, at);
        // the dates: one panel at a time, all four old parts, same values sent
        await page.click('[data-ach-period]'); assert.equal(await shown(page, '[data-ach-panel]'), 0, at + ': one panel at a time');
        for (const s of ['[name=from]', '[name=to]', 'button[type=submit]', '[data-fc-status]']) assert.equal(await shown(page, '.fc-filters ' + s), 1, at + ' ' + s);
        assert.match(await page.textContent('.fc-filters [data-fc-status]'), /آخر إقفال/);
        assert.ok(await page.evaluate(() => document.scrollingElement.scrollWidth <= innerWidth), at + ': dates fit');
        await period(page, '2026-10-01', '2026-10-31'); assert.equal(await page.textContent('[data-ach-period]'), 'أكتوبر', at); assert.equal(await shown(page, '.fc-filters'), 0, at + ': closes after apply');
        await page.click('[data-ach-period]'); assert.deepEqual(await period(page, '2026-11-05', '2026-11-20'), ref, at + ': same values as the old form');
        // refresh, and an error that must be seen
        let n = await page.evaluate(() => sent.length); await page.click('[data-ach-reload]'); await page.waitForTimeout(300);
        assert.equal(await page.evaluate(() => sent.length), n + 1, at + ': refresh loads'); assert.deepEqual(await page.evaluate(() => sent[sent.length - 1]), ref);
        await page.evaluate(() => { window.failNext = true; }); await page.click('[data-ach-reload]'); await page.waitForTimeout(300);
        assert.equal(await page.locator('.fc-filters [data-fc-status]:visible').textContent(), 'رسالة تجريبية', at + ': the error shows with the dates closed'); assert.equal(await shown(page, '.fc-filters [name=from]'), 0);
        await page.click('[data-ach-reload]'); await page.waitForTimeout(300); assert.equal(await shown(page, '.fc-filters'), 0, at + ': and goes away');
        if (id === 'cases') assert.equal(await shown(page, '[data-cs-case]'), 1); else for (const a of ['bank-statement', 'pos-request']) assert.equal(await shown(page, '[data-fin-action="' + a + '"]'), 1, at + ' ' + a);
      }
      // back: section by section
      if (phone) { await page.click('[data-ach] [data-acs-back]'); await page.waitForTimeout(500); assert.equal(await page.getAttribute('[data-ach]', 'data-ach'), 'cases', 'back → the section before'); }
      // leaving the trial puts the old header back exactly (same period as before the change)
      await go(page, 'payments'); assert.equal(await page.locator('[data-ach]').count(), 0); assert.equal(await shown(page, '.fc-filters [name=from]'), 1); assert.equal(await shown(page, '.fc-filters [data-fc-reload]'), 1);
      if (phone) assert.equal(await shown(page, '.acs-mbar [data-acs-back]'), 1);
      assert.equal(await page.evaluate(() => document.querySelector('.fc-workspace').innerHTML), old, width + ': the old section is the same markup as before the trial sections were opened');
      // a section drawn by another module (pricing) keeps its menu bar
      if (phone) { await go(page, 'cases'); await go(page, 'supplies'); assert.equal(await shown(page, '.acs-mbar [data-acs-open]'), 1, 'pricing: menu bar is back'); }
      assert.deepEqual(errors, []); await page.close();
    }
    const { page } = await H.open(browser, { width: 390, role: 'financial_manager' }); await page.addScriptTag({ path: path.join(H.ROOT, 'assets/js/finance/accounts-header.js') });
    const names = await page.evaluate(() => { const f = (a, b) => SSMPDAccountsHeader.periodName(a, b, '2026-12-25'); return [f('2026-12-01', '2026-12-25'), f('2026-12-01', '2026-12-10'), f('2026-11-01', '2026-11-30'), f('2025-02-01', '2025-02-28'), f('2026-12-05', '2026-12-05'), f('2026-11-20', '2026-12-05'), f('2025-12-20', '2026-01-05'), f('', '')]; });
    assert.deepEqual(names, ['الشهر ده', '1 – 10 ديسمبر', 'نوفمبر', 'فبراير 2025', '5 ديسمبر', '20 نوفمبر – 5 ديسمبر', '20 ديسمبر 2025 – 5 يناير 2026', 'الفترة']);
    console.log('accounts-header-calm-ui: OK');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
