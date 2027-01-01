// ci:fast
// HR «حساب مرتب» result table on phones (owner 2026-12-09 «صلحها»): the two-column table (البند / القيمة) inherited the shared
// .wp-table min-width 560px and its value column was cut off in a 336px window at 390. Real screen (tests/helpers/hr-payroll-calc-page.cjs:
// index.html stylesheets + workforce-prices / hr-payroll-workspace / hr-navigation, fake server, fake names), as the roles that really use it
// (general manager; financial manager with HR access — clinic_people.manage()), at 390 and 1280: «المالية» ← «الرواتب والاستحقاقات» ←
// «حساب مرتب من الحضور» ← pick the employee ← «حساب من السجلات المعتمدة» (hr_payroll_calculate, read only). The table and every value cell
// sit inside the window, long labels wrap, values are LTR, no horizontal page overflow; ✕ closes the window (rule 10). The wide HR lists keep
// their 560px minimum (only this table changed).
const assert = require('node:assert/strict'), fs = require('fs'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs');
const { page: html, ROOT } = require('./helpers/hr-payroll-calc-page.cjs');
(async () => {
  const browser = await chromium.launch(), done = [];
  try {
    for (const role of ['general_manager', 'financial_manager']) for (const width of [390, 1280]) {
      const page = await browser.newPage({ viewport: { width, height: 844 } }), errors = [];
      page.on('pageerror', e => errors.push(e.message));
      await page.route('https://hrcalc.test/**', r => { const u = new URL(r.request().url());
        if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: html({ role }) });
        const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
        return r.fulfill({ status: 404, body: '' }); });
      await page.goto('https://hrcalc.test/');
      await page.click('[data-hr-group="money"]'); await page.click('[data-hr-open="payroll"]');
      await page.click('[data-hrp="calculate"]'); await page.waitForSelector('.wp-modal form');
      await page.locator('.wp-modal [name=person_id]').evaluate(el => { el.value = 'p1'; el.dispatchEvent(new Event('change', { bubbles: true })); });
      await page.click('.wp-modal [data-hrp="calc-now"]');
      await page.waitForSelector('.wp-modal [data-calc] table');
      assert(await page.evaluate(() => calls.includes('hr_payroll_calculate')), 'pressing the button asks the server (read only)');
      const m = await page.evaluate(() => {
        const modal = document.querySelector('.wp-modal').getBoundingClientRect(), t = document.querySelector('.wp-modal [data-calc] table'), tr = t.getBoundingClientRect(), box = t.parentElement;
        const vals = [...t.querySelectorAll('tbody td:last-child')].map(td => { const r = td.getBoundingClientRect(); return { l: r.left, r: r.right, txt: td.textContent, bidi: getComputedStyle(td).unicodeBidi, ws: getComputedStyle(td).whiteSpace }; });
        const labels = [...t.querySelectorAll('tbody td:first-child')].map(td => td.getBoundingClientRect().height);
        const wide = document.querySelector('.wp-detail .wp-table table');
        return { modal: { l: modal.left, r: modal.right }, table: { l: tr.left, r: tr.right, w: tr.width }, scroll: box.scrollWidth - box.clientWidth, vals, labels,
          page: document.documentElement.scrollWidth - document.documentElement.clientWidth, wideMin: wide ? getComputedStyle(wide).minWidth : null };
      });
      const tag = role + '@' + width;
      assert(m.table.l >= m.modal.l - 0.5 && m.table.r <= m.modal.r + 0.5, tag + ': the table is inside the window ' + JSON.stringify(m.table) + ' ' + JSON.stringify(m.modal));
      assert(m.scroll <= 1, tag + ': the table box does not scroll sideways (' + m.scroll + 'px)');
      assert(m.vals.length >= 12, tag + ': every row has its value');
      for (const v of m.vals) { assert(v.l >= m.modal.l - 0.5 && v.r <= m.modal.r + 0.5, tag + ': value «' + v.txt + '» inside the window'); assert.equal(v.bidi, 'plaintext'); assert.equal(v.ws, 'nowrap'); assert.match(v.txt, /^[0-9.,-]*$/, 'value digits 0-9'); }
      assert.equal(m.page, 0, tag + ': no horizontal page overflow');
      if (width === 390) assert(m.labels.some(h => h > 40), tag + ': a long label wraps to a second line');
      if (m.wideMin) assert.equal(m.wideMin, '560px', 'the wide HR lists keep their minimum width');
      // the month of the salary is the one on the screen; the month whose revenue carries it is a choice, sent with the request (owner 2027-01-01)
      const own = page.locator('.wp-modal [data-chm-q=for] button'); assert.equal(await own.count(), 1); assert.equal(await own.isDisabled(), true, tag + ': the month of the salary is fixed');
      const pick = page.locator('.wp-modal [data-chm-q=charge] .chm-c button[data-m]').first(), m0 = await pick.getAttribute('data-m'); await pick.click(); assert.equal(await pick.getAttribute('aria-pressed'), 'true');
      await page.fill('.wp-modal [name=reference]', 'PAY-1'); await page.fill('.wp-modal [name=note]', 'راجعت الورديات'); await page.click('.wp-modal [type=submit]'); await page.waitForFunction(() => calls.includes('clinic_finance_charge_month'));
      const sent = await page.evaluate(() => window.sent && window.sent.clinic_finance_charge_month); assert.equal(sent.p_action, 'hr_payroll'); assert.equal(sent.p.person, 'p1'); assert.match(sent.p.month, /^20\d\d-\d\d$/); assert.equal(sent.p.month_charge, m0); assert.match(sent.p.token, /^[0-9a-f-]{36}$/);
      assert(!(await page.evaluate(() => calls.includes('hr_payroll_prepare'))), tag + ': one way only');
      if (!(await page.locator('.wp-modal').count())) { assert.deepEqual(errors, []); done.push(tag); await page.close(); continue; }
      await page.click('.wp-modal [data-close]');
      assert.equal(await page.locator('.wp-modal').count(), 0, tag + ': ✕ closes the window');
      assert.deepEqual(errors, []);
      done.push(tag); await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS hr payroll calc table on phones (' + done.join(', ') + '): inside the window, values LTR, labels wrap, no page overflow, ✕ closes');
})().catch(e => { console.error(e); process.exit(1); });
