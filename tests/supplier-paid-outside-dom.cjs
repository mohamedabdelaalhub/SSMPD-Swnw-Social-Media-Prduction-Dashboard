// «سداد من خارج الخزينة» (mig 20270103303000): a real browser at 390 and 1280, the real supplier page and functions. While the switch is off nothing shows; the accountant records what a partner
// paid, with a photo; the same money a second time is shown before it is sent; the accountant cannot approve it; the financial manager sees who, when, the debts and the photo, and approves.
// Every button is pressed; ✕ and «إلغاء» close; no ledger account of cash moves. Invented data.
const { PGlite } = require('@electric-sql/pglite'), assert = require('node:assert/strict'), fs = require('fs'), { chromium } = require('./helpers/page-playwright.cjs');
const { stand, U, PAGE } = require('./fixtures/pay-credit-choice-stand.cjs'), B = require('./fixtures/supplier-page-browser.cjs'), { MORE } = require('./fixtures/supplier-outside-shapes.cjs'), mig = f => fs.readFileSync('supabase/migrations/' + f + '.sql', 'utf8');
const PNG = { name: 'receipt.png', mimeType: 'image/png', buffer: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64') };
const shot = async (page, name, width) => { if (process.env.SHOT) await page.screenshot({ path: process.env.SHOT + name + '-' + width + '.jpg', type: 'jpeg', quality: 88, fullPage: !/window/.test(name) }); };
(async () => {
  const br = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [1280, 390]) {
      const db = await stand(new PGlite()), ACC = U(1), FM = U(2), SUP = U(12), q = async s => (await db.query(s)).rows;
      for (const s of [PAGE, MORE, ...['20261224400000_supplier_page', '20261224470000_pay_credit_choice', '20261224480000_supplier_page_credit_lines', '20270103302000_supplier_one_list', '20270103303000_supplier_paid_outside'].map(mig),
        "create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$ select nullif(current_setting('t.me', true), '')::uuid $$",
        "grant usage on schema storage, clinic_finance to authenticated; grant select, insert on storage.objects to authenticated",
        "insert into clinic_finance.accounts values ('3399', 'جاري شريك تجربة', 'equity'); insert into clinic_finance.partners(name, account) values ('شريك تجربة', '3399')"]) await db.exec(s);
      const as = async (who, a, p) => { await db.exec(`set t.me='${who}'`); return (await db.query('select public.clinic_finance_asset_choice($1, $2::jsonb) r', [a, JSON.stringify(p)])).rows[0].r; };
      for (const [ref, name, cost, t] of [['T-310', 'صيانة جهاز تجربة', 1000, 800], ['T-311', 'تركيب تجربة', 2000, 801]]) { const c = await as(ACC, 'request', { choice: 'expense', funding: 'supplier', supplier_id: SUP, supplier_ref: ref, name, cost, expense_account: '5123', token: U(t) }); await as(FM, 'review', { id: c.id, approve: true, note: 'معتمد' }); }
      const cash = async () => Number((await q("select coalesce(sum(l.debit - l.credit), 0) v from clinic_finance.lines l where l.account in ('1111', '1112')"))[0].v), before = await cash();
      const enter = async (me, role) => { const x = await B.open(br, db, { width, me, role }); await x.go('suppliers'); await x.page.click('[data-sup="' + SUP + '"]'); await x.page.waitForSelector('[data-sp-page] .sp-st'); return x; };
      let { page, errors } = await enter(ACC, 'accountant'); await page.waitForTimeout(300);
      assert.equal(await page.locator('[data-sp="outside"]').count(), 0, 'the switch is off: no button'); assert.deepEqual(errors, []); await page.close();

      await db.exec('update clinic_finance.supplier_outside_settings set enabled = true'); ({ page, errors } = await enter(ACC, 'accountant')); await page.waitForSelector('[data-sp="outside"]');
      assert.deepEqual(await B.look(page), []); await shot(page, '0-supplier', width);
      const owed = Number((await q(`select clinic_finance.supplier_balance('${SUP}') v`))[0].v), W = '.sp-out', err = () => page.locator(W + ' [data-err]').innerText(), send = () => page.click(W + ' [type="submit"]');
      await page.click('[data-sp="outside"]'); await page.waitForSelector(W + ' [data-who]'); assert.equal(await page.locator(W + ' [data-kind]').count(), 0, 'partners only: no choice of payer'); await page.click(W + ' [data-no]'); assert.equal(await page.locator(W).count(), 0);
      await page.click('[data-sp="outside"]'); await page.waitForSelector(W + ' [data-who]'); await page.click(W + ' [data-x] >> nth=1'); assert.equal(await page.locator(W).count(), 0);
      await page.click('[data-sp="outside"]'); await page.waitForSelector(W + ' [data-who]');
      // each missing thing is named
      await send(); assert.equal(await err(), 'اختر من دفع المبلغ'); await page.selectOption(W + ' [data-who]', { label: 'شريك تجربة' }); await send(); assert.equal(await err(), 'اكتب المبلغ');
      await page.fill(W + ' [data-amt]', '999999'); await page.waitForSelector(W + ' [data-lines] .sp-err'); await send(); assert.match(await err(), /أكبر من المستحق/);
      await page.fill(W + ' [data-amt]', '1200'); await page.waitForSelector(W + ' [data-lines] .sp-r'); await send(); assert.equal(await err(), 'اكتب تاريخ الدفع');
      const today = (await q("select (now() at time zone 'Africa/Cairo')::date::text d"))[0].d; await page.fill(W + ' [data-day]', today); await send(); assert.match(await err(), /أرفق صورة/);
      await page.setInputFiles(W + ' [data-file]', { name: 'x.txt', mimeType: 'text/plain', buffer: Buffer.from('x') }); assert.match(await err(), /صورة أو ملف PDF/); await page.setInputFiles(W + ' [data-file]', PNG); assert.match(await page.locator(W + ' [data-pick-file]').innerText(), /تم إرفاق/);
      assert.match(await page.locator(W + ' [data-say]').innerText(), /لا تتغير الخزينة ولا الأدراج[\s\S]*1,200[\s\S]*الحساب الجاري للشريك/); assert.deepEqual(await B.look(page), []); await shot(page, '1-window-record', width);
      await send(); await page.waitForSelector(W, { state: 'detached' }); assert.equal(Number((await q(`select clinic_finance.supplier_balance('${SUP}') v`))[0].v), owed, 'nothing moves before the approval');
      // the same money again: shown first, sent only after the person says it is another payment. Typing again asks again
      await page.waitForSelector('[data-sp="outside"]'); await page.click('[data-sp="outside"]'); await page.waitForSelector(W + ' [data-who]'); await page.selectOption(W + ' [data-who]', { label: 'شريك تجربة' }); await page.fill(W + ' [data-day]', today); await page.setInputFiles(W + ' [data-file]', PNG);
      const same = owed - 1200 >= 1200 ? '1200' : null; if (same) { await page.fill(W + ' [data-amt]', same); await send(); await page.waitForSelector(W + ' [data-sure]'); await send(); assert.match(await err(), /راجع التسجيل المشابه/); await shot(page, '2-window-similar', width); await page.fill(W + ' [data-amt]', '50'); assert.equal(await page.locator(W + ' [data-sure]').count(), 0); }
      await page.click(W + ' [data-no]'); assert.equal((await q("select count(*)::int c from clinic_finance.supplier_actions where method = 'outside'"))[0].c, 1);
      assert.match(await page.locator('[data-box="req"]').innerText(), /1,200[\s\S]*مستني الاعتماد/); assert.equal(await page.locator('[data-sp="review"]').count(), 0, 'who recorded it has no approval'); assert.deepEqual(errors, []); await page.close();

      ({ page, errors } = await enter(FM, 'financial_manager')); await page.waitForSelector('[data-sp="outside"]'); await page.click('[data-sp="review"]'); await page.waitForSelector(W + ' [data-photo]');
      const t = await page.locator(W).innerText(); for (const x of [/شريك تجربة/, /محاسب|تجربة/, /الخزينة[\s\S]*لا تتغير/, /1,200/]) assert.match(t, x); assert.deepEqual(await B.look(page), []); await shot(page, '3-window-approve', width);
      await page.click(W + ' [data-photo]'); await page.waitForFunction(() => window.opened.some(x => /suppliers\//.test(x || '')));
      await page.click(W + ' .calm-dlg-f [data-no]'); await page.click(W + ' .calm-dlg-f [data-no]'); assert.equal(await err(), 'اكتب سبب الرفض'); await page.click(W + ' [data-x] >> nth=0'); assert.equal(await page.locator(W).count(), 0);
      await page.click('[data-sp="review"]'); await page.waitForSelector(W + ' [type="submit"]'); await send(); await page.waitForSelector(W, { state: 'detached' });
      await page.waitForFunction(() => /دفعها شريك تجربة/.test((document.querySelector('[data-box="settled"]') || {}).innerText || '')); await shot(page, '4-after', width);
      assert.equal(Number((await q(`select clinic_finance.supplier_balance('${SUP}') v`))[0].v), owed - 1200); assert.equal(await cash(), before, 'no cash moved');
      assert.deepEqual((await q("select l.account, l.debit::int d, l.credit::int c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id join clinic_finance.supplier_actions a on a.id = e.source_id where a.method = 'outside' order by l.debit desc")), [{ account: '2111', d: 1200, c: 0 }, { account: '3399', d: 0, c: 1200 }]);
      assert.deepEqual(errors, []); await page.close();
    }
    console.log('PASS supplier-paid-outside-dom: 1280 and 390'); await br.close(); process.exit(0);
  } catch (e) { console.error(e); await br.close(); process.exit(1); }
})();
