// «صفحة المورد» with a maintenance invoice on credit (mig 20261224480000): a real browser at 390 and 1280, the real screens and functions. It is an open invoice by its name with
// what is left; it opens no store document; «سداد» pays a part of it and the page reads again. Invented data.
const { PGlite } = require('@electric-sql/pglite'), assert = require('node:assert/strict'), fs = require('fs'), { chromium } = require('./helpers/page-playwright.cjs');
const { stand, U, PAGE } = require('./fixtures/pay-credit-choice-stand.cjs'), B = require('./fixtures/supplier-page-browser.cjs'), mig = f => fs.readFileSync('supabase/migrations/' + f + '.sql', 'utf8');
(async () => {
  const br = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [1280, 390]) {
      const db = await stand(new PGlite()), ACC = U(1), FM = U(2), SUP = U(12);
      for (const s of [PAGE, mig('20261224400000_supplier_page'), mig('20261224470000_pay_credit_choice'), mig('20261224480000_supplier_page_credit_lines'),
        "create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$ select nullif(current_setting('t.me', true), '')::uuid $$"]) await db.exec(s);
      const as = async (who, a, p) => { await db.exec(`set t.me='${who}'`); return (await db.query('select public.clinic_finance_asset_choice($1, $2::jsonb) r', [a, JSON.stringify(p)])).rows[0].r; };
      const c = await as(ACC, 'request', { choice: 'expense', funding: 'supplier', supplier_id: SUP, supplier_ref: 'T-310', name: 'صيانة <i>تجربة</i>', cost: 900, expense_account: '5123', token: U(800) }); await as(FM, 'review', { id: c.id, approve: true, note: 'معتمد' });
      const { page, errors, go } = await B.open(br, db, { width, me: FM, role: 'financial_manager' }), open = page.locator('[data-box="open"]');
      await go('suppliers'); await page.click('[data-sup="' + SUP + '"]'); await page.waitForSelector('[data-sp-page] .sp-st');
      let t = await open.innerText(); assert.match(t, /صيانة <i>تجربة<\/i> — فاتورة T-310/); assert.match(t, /900/); assert.equal(await open.locator('[data-sp="invoice"]').count(), 0, 'no store document behind it'); assert.ok(!/مصروف على الحساب/.test(await page.locator('[data-sp-page]').innerText().then(x => x.split('كشف')[0])), 'not a second time under «other»');
      assert.deepEqual(await B.look(page), []);
      if (process.env.SHOT) await page.screenshot({ path: process.env.SHOT + width + '.png', fullPage: true });
      await page.click('[data-sp="pay"]'); await page.waitForSelector('.spay-back [data-mode="pick"]'); await page.click('.spay-back [data-mode="pick"]'); const line = page.locator('.spay-back [data-pick="' + c.id + '"]'); await line.locator('[data-chk]').check(); await line.locator('[data-amt]').fill('350');
      await page.fill('.spay-back [data-ref]', 'TRX-1'); await page.fill('.spay-back [data-note]', 'دفعة'); await page.click('.spay-back [data-send]'); await page.click('.spay-back [data-spay-done]');
      await page.waitForFunction(() => /محجوز لطلب مستني/.test((document.querySelector('[data-box="open"]') || {}).innerText || '')); assert.match(await open.innerText(), /350/); assert.deepEqual(errors, []); await page.close();
    }
    console.log('PASS supplier-page-credit-lines-dom: 1280 and 390'); await br.close(); process.exit(0);
  } catch (e) { console.error(e); await br.close(); process.exit(1); }
})();
