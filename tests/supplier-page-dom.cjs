// «صفحة المورد» (owner 2026-12-24): a real browser at 390 and 1280, the real accounting shell and supplier screens, every RPC answered by PGlite with the real migrations. Each button is
// pressed as the role that uses it (rule 9): the financial manager pays, links, returns, reviews, prints, edits, uploads; the accountant has no review and no store buttons; a read-only
// account gets no button; a person without the finance view is refused. ✕ and → (rule 10), search by typing (rule 12), and what the section had is still there (rule 11).
const { PGlite } = require('@electric-sql/pglite'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const F = require('./fixtures/supplier-page.cjs'), B = require('./fixtures/supplier-page-browser.cjs'), { U, S, IT } = F, ACC = U(1), FM = U(2);
(async () => {
  const br = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [1280, 390]) {
      const db = await F.stand(new PGlite(), [F.read('supabase/migrations/20261224400000_supplier_page.sql')]), D = F.drawn(); await db.exec(D.sql + F.event(S.books, 60, 3, 'مصاريف نقل'));
      const { page, errors, calls, go } = await B.open(br, db, { width, me: FM, role: 'financial_manager' });
      const txt = s => page.locator(s).first().innerText(), box = id => page.locator('[data-box="' + id + '"]'), openPage = async id => { await page.click('[data-sup="' + id + '"]'); await page.waitForSelector('[data-sp-page="' + id + '"] .sp-st'); };
      const unfold = async id => { const b = box(id); if (await b.evaluate(e => e.tagName === 'DETAILS' && !e.open)) await b.locator('summary h2').click({ position: { x: 5, y: 5 } }); };
      await go('suppliers'); await page.waitForSelector('[data-sup]');
      // the list
      assert.match(await txt('[data-owed]'), /93,360/); assert.match(await txt('[data-ours]'), /2,200/);
      assert.deepEqual(await page.locator('[data-sup]').evaluateAll(a => a.map(x => x.dataset.sup)), [S.amal, S.noor, S.delta, S.books, S.salam, S.care]);
      assert.deepEqual(await B.look(page), []);
      assert.deepEqual(await page.locator('[data-chip]').allInnerTexts(), ['6\nالكل', '4\nعلينا', '4\nمحتاج إجراء', '1\nلينا عنده']);
      await page.fill('[data-sp-q]', '٤٦٠٢'); assert.equal(await page.locator('[data-sup]').count(), 1, 'found by an invoice number, Arabic digits too'); await page.fill('[data-sp-q]', 'امل'); assert.equal(await page.locator('[data-sup]').getAttribute('data-sup'), S.amal); await page.fill('[data-sp-q]', '');
      await page.click('[data-chip="ours"]'); assert.equal(await page.locator('[data-sup]').count(), 1); await page.click('[data-chip="all"]');
      // nothing of the section went away
      for (const a of ['supplier-returns', 'supplier-pay', 'supplier-cheques', 'supplier-invoices', 'supplier-action', 'supplier-opening', 'supplier-receive', 'open-disbursement']) assert.ok(await page.locator('[data-fc-body] [data-fin-action="' + a + '"]').first().isVisible(), a + ' still there');
      assert.ok(await page.locator('.fc-filters').isVisible()); assert.equal(await page.evaluate(() => window.scrollY), 0, 'opens at the top');
      // the page
      await openPage(S.noor); assert.match(await txt('[data-balance]'), /29,700 ج\.م/); assert.deepEqual(await B.look(page), []); assert.ok(!(await page.locator('.fc-filters').isVisible()), 'one screen at a time');
      assert.deepEqual(await page.locator('.sp-acts .calm-btn').allInnerTexts(), ['سداد', 'فاتورة جديدة', 'مرتجع']);
      assert.match(await box('open').innerText(), /4602[\s\S]*عمرها 46 يوم[\s\S]*مش متسجل/); assert.ok(!/متأخرة/.test(await box('open').innerText()), 'no credit days → never «متأخرة»');
      assert.match(await box('settled').innerText(), /4518[\s\S]*إنستاباي · SP-/); assert.match(await box('req').innerText(), /طلب سداد 15,000[\s\S]*السبب: صورة الفاتورة مش مرفقة/); assert.match(await box('stmt').innerText(), /رصيد أول المدة/);
      if (width < 861) assert.equal(await box('ret').evaluate(e => e.open), false, 'folded on a phone'); await unfold('chq'); assert.match(await box('chq').innerText(), /تحت الصرف/); await unfold('items'); assert.match(await box('items').innerText(), /زاد 5\.2%/);
      const sw = await page.evaluate(() => document.scrollingElement.scrollWidth); assert.ok(sw <= width + 1, 'no sideways scroll ' + sw);
      // «سداد»: the existing window, this supplier chosen; ✕
      await page.click('[data-sp="pay"]'); await page.waitForSelector('.spay-back [data-send]'); assert.equal(await page.locator('.spay-back [data-sup]').inputValue(), S.noor); await page.click('[data-spay-close]');
      // «اربطها»: the existing link window for this payment, then the page reads again by itself
      await page.waitForSelector('[data-box="open"]'); await page.click('[data-sp="link"]'); await page.waitForSelector('.spay-back [data-save]'); assert.match(await txt('.spay-back'), /5,000/);
      await page.locator('.spay-back [data-pick]').first().locator('[data-chk]').check(); await page.click('.spay-back [data-save]'); await page.waitForSelector('.spay-back [data-send]'); await page.click('[data-spay-close]');
      await page.waitForFunction(() => !document.querySelector('[data-sp="link"]') && document.querySelector('.sp-st')); assert.match(await txt('[data-balance]'), /29,700/, 'linking moves no money'); assert.match(await box('open').innerText(), /10,000/);
      // «مرتجع»: pick the invoice by typing, then the existing window
      await page.click('[data-sp="return"]'); await page.fill('.sp-win [data-q]', '4655'); await page.locator('.sp-win [data-id]').click(); await page.waitForSelector('.sret-back [data-send]'); assert.match(await txt('.sret-back h3'), /4655/); await page.click('[data-sret-close]');
      // an invoice opens straight, → closes it
      await page.locator('[data-sp="invoice"]').first().click(); await page.waitForSelector('.sinv-back dl'); assert.match(await txt('.sinv-back h3'), /4602/); await page.click('[data-sinv-back]'); assert.equal(await page.locator('.sinv-back').count(), 0);
      // papers
      const printed = () => page.evaluate(() => window.printed.length), pr = async s => { const x = await printed(); await page.locator(s).first().click(); await page.waitForFunction(k => window.printed.length > k, x); return page.evaluate(() => window.printed[window.printed.length - 1]); };
      assert.match(await pr('[data-sp="voucher"]'), /إذن صرف/); await unfold('ret'); assert.match(await pr('[data-sp="note"]'), /إشعار مدين/); const st = await pr('[data-sp="print"]'); assert.match(st, /كشف حساب مورد/); assert.match(st, /29,700\.00/);
      for (const x of ['.calm-dlg-h button >> nth=0', '.calm-dlg-h button >> nth=1', 'Escape']) { await page.click('[data-box="stmt"] [data-per]'); await page.waitForSelector('.sp-win dialog[open]'); assert.deepEqual(await B.look(page), []); if (x === 'Escape') await page.keyboard.press(x); else await page.click(x); await page.waitForSelector('.sp-win', { state: 'detached' }); }
      await page.click('[data-box="stmt"] [data-per]'); await page.locator('.sp-win [data-from]').fill(new Date(Date.now() - 20 * 864e5).toISOString().slice(0, 10)); await page.click('.sp-win [type="submit"]'); await page.waitForFunction(() => !/4602 \(/.test(document.querySelector('.sp-st').innerText)); assert.match(await box('stmt').innerText(), /رصيد أول المدة/);
      // the review of a request that waits
      await page.locator('[data-sp="review"]').first().click(); await page.waitForSelector('.sret-back [data-yes]'); await page.click('[data-sret-close]');
      // the data: a bad value is refused in words, a good one is saved, «متأخرة» appears
      await unfold('data'); await page.click('[data-sp="edit"]'); assert.deepEqual(await B.look(page), [], 'the form has the filled button now'); await page.fill('[name="credit_days"]', '999'); await page.click('[data-sp-form] [type="submit"]'); await page.waitForFunction(() => /365/.test(document.querySelector('[data-sp-err]').textContent));
      await page.fill('[name="credit_days"]', '30'); await page.fill('[name="bank_account"]', '0000 1234'); await page.fill('[name="address"]', '<b>شارع</b>'); await page.click('[data-sp-form] [type="submit"]'); await page.waitForSelector('[data-sp-form]', { state: 'detached' });
      assert.match(await box('open').innerText(), /متأخرة 16 يوم/); assert.match(await box('data').innerText(), /00001234/); assert.match(await box('data').innerText(), /<b>شارع<\/b>/, 'text stays text');
      // a file: chosen, uploaded, opened by a short-lived link, taken off
      await unfold('docs'); await page.locator('[data-box="docs"] [data-sp="upload"]').last().click(); await page.click('.sp-win [type="submit"]'); assert.match(await txt('.sp-win [data-err]'), /اختار الملف/);
      await page.setInputFiles('.sp-win [name="file"]', { name: 'x.txt', mimeType: 'text/plain', buffer: Buffer.from('x') }); await page.click('.sp-win [type="submit"]'); assert.match(await txt('.sp-win [data-err]'), /صورة أو PDF/);
      await page.selectOption('.sp-win [name="kind"]', 'register'); await page.setInputFiles('.sp-win [name="file"]', { name: 'سجل.pdf', mimeType: 'application/pdf', buffer: Buffer.from('x') }); await page.click('.sp-win [type="submit"]'); await page.waitForSelector('.sp-win', { state: 'detached' });
      assert.match(await box('docs').innerText(), /السجل التجاري[\s\S]*سجل\.pdf/); await page.locator('[data-sp="file"]').first().click(); await page.waitForFunction(() => window.opened.some(u => /suppliers\//.test(u)));
      await page.click('[data-sp="docs-open"]'); await page.locator('[data-sp="url"]').first().click(); assert.ok(await page.evaluate(() => window.opened.some(u => u === 'https://example.test/4710')));
      page.once('dialog', d => d.accept()); await page.locator('[data-sp="file-drop"]').first().click(); await page.waitForSelector('[data-sp="file-drop"]', { state: 'detached' });
      // ways out: ✕ and → to the list, the arrow of the shell too
      await page.click('[data-sp="close"]'); await page.waitForSelector('[data-sup]'); await openPage(S.books); assert.match(await txt('[data-other]'), /60/); assert.match(await box('other').innerText(), /مصاريف نقل/); await page.click('[data-sp="back"]'); await page.waitForSelector('[data-sup]');
      await openPage(S.salam); assert.match(await txt('.sp-hero'), /لينا عنده دلوقتي[\s\S]*2,200/); await page.evaluate(() => window.SSMPDBackNav.back()); await page.waitForSelector('[data-sup]'); assert.ok(await page.locator('.fc-filters').isVisible());
      assert.ok(!calls.some(c => /supplier_pay:request|supplier_return:request|supplier_command/.test(c)), 'opening a flow sends nothing'); assert.deepEqual(errors, []); await page.close();

      // an invoice settled from the platforms' account reads as settled, with its day, and is not among the open ones
      { const z = F.invoice(S.care, 'PLT-1', 18, [[IT.box, 700, 1]]), en = U(990); await db.exec(z.sql + `insert into clinic_finance.accounts values('2112','مستحقات منصات الحجز','liability') on conflict do nothing;insert into clinic_finance.entries(id,source,source_id,description) values('${en}','supplier_platform_offset','${z.id}','تجربة');insert into clinic_finance.lines values('${en}','2111',700,0),('${en}','2112',0,700);` + F.event(S.care, -700, 15, 'سداد PLT-1 — قيد ' + en));
        const y = await B.open(br, db, { width, me: FM, role: 'financial_manager' }); await y.go('suppliers'); await y.page.click('[data-sup="' + S.care + '"]'); await y.page.waitForSelector('.sp-st'); assert.match(await y.page.locator('[data-box="settled"]').textContent(), /PLT-1[\s\S]*اتسددت من حساب المنصات · \d\d\/\d\d\/\d{4}/);
        assert.ok(!/PLT-1/.test(await y.page.locator('[data-box="open"]').textContent())); assert.deepEqual(y.errors, []); await y.page.close(); }

      // the accountant: no store, no review; pays and edits. Seen from his page
      let x = await B.open(br, db, { width, me: ACC, role: 'accountant' }); await x.go('suppliers'); await x.page.click('[data-sup="' + S.noor + '"]'); await x.page.waitForSelector('.sp-st');
      assert.deepEqual(await x.page.locator('.sp-acts .calm-btn').allInnerTexts(), ['سداد']); assert.equal(await x.page.locator('[data-sp="review"]').count(), 0); assert.match(await x.page.locator('[data-box="data"]').textContent(), /00001234/); await x.page.close();
      // a read-only account: everything to read, nothing to press, no bank account
      x = await B.open(br, db, { width, me: FM, role: 'viewer', set: `set t.sup='1';` }); await x.go('suppliers'); await x.page.click('[data-sup="' + S.noor + '"]'); await x.page.waitForSelector('.sp-st');
      for (const a of ['pay', 'new', 'return', 'link', 'edit', 'upload', 'review', 'file-drop']) assert.equal(await x.page.locator('[data-sp="' + a + '"]').count(), 0, a); assert.ok(!/00001234|حساب البنك/.test(await x.page.locator('.sp').first().textContent())); await x.page.close(); await db.exec('reset t.sup');
      // without the finance view the server refuses, and the screen says so with a way out
      x = await B.open(br, db, { width, me: U(3), role: 'reception' }); await x.go('suppliers'); await x.page.waitForSelector('.sp-err'); assert.match(await x.page.locator('.sp-err').innerText(), /ليس لديك صلاحية/); assert.equal(await x.page.locator('[data-sup]').count(), 0); assert.ok(await x.page.locator('[data-sp="close"]').isVisible()); await x.page.close();
    }
    console.log('supplier-page-dom: PASS');
  } finally { await br.close(); }
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
