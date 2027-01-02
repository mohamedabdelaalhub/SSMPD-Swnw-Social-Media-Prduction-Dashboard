// «اللي علينا واللي لينا» (owner 2026-12-24): a real browser at 390 and 1280, the real accounting shell, every RPC answered by PGlite with the real migrations. The first item of «الصرف والمستحقات»;
// both totals, ages, what is outside them; the next step per row; a supplier's page and an entity's page; each button opens the existing flow on that entity and sends nothing (rule 9);
// ✕, → and the shell's arrow (rule 10); search by typing (rule 12); own claims only for the accountant; refused without the finance view.
const { PGlite } = require('@electric-sql/pglite'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const F = require('./fixtures/supplier-page.cjs'), O = require('./fixtures/owe-overview.cjs'), B = require('./fixtures/supplier-page-browser.cjs'), { U, S } = F, { E } = O, FM = U(2);
(async () => {
  const br = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [1280, 390]) {
      const db = await F.stand(new PGlite(), [O.CLAIMS, F.read('supabase/migrations/20261224400000_supplier_page.sql'), F.read('supabase/migrations/20270103304000_owe_overview.sql')]), C = O.drawnClaims(); await db.exec(F.drawn().sql + C.sql);
      const { page, errors, calls, go } = await B.open(br, db, { width, me: FM, role: 'financial_manager' }), txt = s => page.locator(s).first().innerText();
      assert.equal(await page.locator('[data-acs-group="dues"] [data-acs-go]').first().getAttribute('data-acs-go'), 'owe', 'the first item');
      await go('owe'); await page.waitForSelector('[data-ent]'); assert.ok(!(await page.locator('.fc-filters').isVisible())); assert.deepEqual(await B.look(page), []);
      assert.deepEqual([await txt('[data-owed]'), await txt('[data-claims]'), await txt('[data-free]'), await txt('[data-platform]'), await txt('[data-ours]')], ['93,300 ج.م', '110,300 ج.م', '−5,000 ج.م', '7,800 ج.م', '2,200 ج.م']);
      assert.deepEqual(await page.locator('[data-side="owe"] .sp-ages b').allInnerTexts(), ['57,300 ج.م', '14,000 ج.م', '27,000 ج.م']); assert.deepEqual(await page.locator('[data-side="ours"] .sp-ages b').allInnerTexts(), ['9,700 ج.م', '26,400 ج.م', '30,000 ج.م']);
      assert.match(await txt('[data-wait]'), /لم تُقدَّم بعد[\s\S]*44,200[\s\S]*من يوم الخدمة[\s\S]*أقدمها منذ 80 يوم/); assert.equal(await page.locator('[data-gone]').count(), 0);
      const ent = k => page.locator('.sp-en[data-ent="' + k + '"]').innerText(), sup = k => page.locator('.sp-en[data-sup="' + k + '"]').innerText();
      assert.match(await ent(E.waha), /متأخرة[\s\S]*تأخر السداد 12 يوم/); assert.match(await ent(E.naqaba), /مرتجعة للتصحيح[\s\S]*صحّحها/); assert.match(await ent(E.riyada), /أرسلها إلى الجهة/); assert.match(await ent(E.nakheel), /أنشئ مطالبة/); assert.match(await ent('name:شركة قديمة'), /تحتاج إلى ربطها بجهة/);
      assert.match(await sup(S.noor), /اربط دفعة 5,000/); assert.match(await sup(S.delta), /اعتمد طلب سداد 6,000/); assert.match(await sup(S.amal), /سدّد الأقدم أولًا/);
      await page.click('.sp-desk summary'); assert.match(await txt('.sp-desk'), /3,400[\s\S]*جهة في الاستقبال[\s\S]*800/); assert.ok(await page.evaluate(w => document.scrollingElement.scrollWidth <= w + 1, width));
      if (process.env.SHOT) await page.screenshot({ path: process.env.SHOT + 'overview-' + width + '.jpg', type: 'jpeg', quality: 88, fullPage: true });
      // a supplier from here: his page, then → back here
      await page.click('.sp-en[data-sup="' + S.noor + '"]'); await page.waitForSelector('[data-sp-page] .sp-st'); assert.match(await txt('[data-balance]'), /29,700/); await page.click('[data-sp="close"]'); await page.waitForSelector('[data-ent]');
      // an entity
      await page.click('.sp-en[data-ent="' + E.waha + '"]'); await page.waitForSelector('[data-owe-page]'); assert.deepEqual(await B.look(page), []); assert.match(await txt('[data-total]'), /62,400/); assert.match(await txt('[data-late]'), /30,000/);
      assert.match(await txt('[data-owe-page]'), /CLM-1021 متأخرة 12 يوم[\s\S]*عمرها 57 يوم[\s\S]*قيمتها 42,000 ج.م · حُصّل 10,850 ج.م · خُصم 1,150 ج.م[\s\S]*11 فاتورة[\s\S]*تحويل بنكي[\s\S]*خدمة من غير موافقة[\s\S]*آخر متابعة/);
      await page.click('[data-owe="batch"]'); await page.waitForSelector('.ec-overlay h3'); assert.match(await txt('.ec-overlay h3'), /CLM-1021/); await page.click('.ec-head button');
      await page.click('.sp-acts [data-owe="collect"]'); await page.fill('.sp-win [data-q]', '1047'); await page.locator('.sp-win [data-id]').click(); await page.waitForSelector('.ec-overlay [data-ec="collect"]'); assert.match(await txt('.ec-overlay h3'), /CLM-1047/);
      await page.click('.ec-overlay [data-ec="collect"]'); await page.waitForSelector('.ec-overlay [name="amount"]'); assert.equal(await page.inputValue('.ec-overlay [name="amount"]'), '14400'); await page.click('.ec-head button');
      await page.click('.sp-acts [data-owe="new"]'); await page.waitForSelector('.ec-overlay [data-choose]'); assert.equal(await page.inputValue('.ec-overlay [name="entity"]'), E.waha); assert.equal(await page.locator('.ec-overlay [data-choose]:not([disabled])').count(), 11, 'the period holds every invoice without a claim'); await page.click('.ec-head button');
      await page.click('.sp-acts [data-owe="follow"]'); await page.fill('.sp-win [data-q]', '1021'); await page.locator('.sp-win [data-id]').click(); await page.waitForSelector('.fc-modal [name="due_date"]'); assert.equal(await page.inputValue('.fc-modal [name="batch"]'), 'CLM-1021'); await page.click('.fc-modal .modal-close');
      // the shell's arrow closes the page first; a written name collects on its own claim
      await page.evaluate(() => window.SSMPDBackNav.back()); await page.waitForSelector('.sp-en[data-ent]'); await page.click('.sp-en[data-ent="name:شركة قديمة"]'); await page.waitForSelector('[data-owe-page]'); assert.match(await txt('[data-owe-page]'), /تحتاج إلى ربطها بجهة/); assert.equal(await page.locator('[data-owe="new"]').count(), 0);
      await page.click('[data-owe="collect"]'); await page.waitForSelector('.ec-overlay [name="amount"]'); assert.equal(await page.inputValue('.ec-overlay [name="amount"]'), '1500'); await page.click('.ec-head button'); await page.click('[data-owe="close"]'); await page.waitForSelector('.sp-en[data-ent]');
      // another section and back; the screen leaves nothing behind
      await go('suppliers'); await page.waitForSelector('.sp-sl [data-sup]'); assert.ok(await page.locator('.fc-filters').isVisible()); assert.equal(await page.locator('[data-fc-page]').count(), 1);
      assert.ok(!calls.some(c => /collect:|_command|:request|:save/.test(c) || /entity_claim_(collect|adjust|batch)/.test(c)), 'nothing is sent by opening'); assert.deepEqual(errors, []); await page.close();
      // something open in another branch: it is named, not added
      assert.equal(await page.isClosed(), true); await db.exec(O.claim(40, { entity: E.waha, day: 1, branch: U(91) }).sql); { const z = await B.open(br, db, { width, me: FM, role: 'financial_manager' }); await z.go('owe'); await z.page.waitForSelector('[data-elsewhere]'); assert.match(await z.page.locator('[data-elsewhere]').innerText(), /فرع آخر تجربة[\s\S]*اختر الفرع من أعلى الصفحة/); assert.equal(await z.page.locator('[data-claims]').innerText(), '110,300 ج.م'); assert.deepEqual(await B.look(z.page), []); await z.page.close(); }
      // the accountant: only what he entered, and it says so
      let x = await B.open(br, db, { width, me: U(1), role: 'accountant' }); await x.go('owe'); await x.page.waitForSelector('[data-claims]'); assert.equal(await x.page.locator('[data-claims]').innerText(), '0 ج.م'); assert.match(await x.page.locator('[data-side="ours"]').innerText(), /التي سجّلتها أنت فقط/); assert.equal(await x.page.locator('[data-owed]').innerText(), '93,300 ج.م'); await x.page.close();
      x = await B.open(br, db, { width, me: FM, role: 'viewer', set: `set t.sup='1';` }); await x.go('owe'); await x.page.click('.sp-en[data-ent="' + E.waha + '"]'); await x.page.waitForSelector('[data-owe-page]'); assert.equal(await x.page.locator('.sp-acts,[data-owe="new"]').count(), 0, 'a read-only account has no button'); await x.page.close(); await db.exec('reset t.sup');
      x = await B.open(br, db, { width, me: U(3), role: 'reception' }); await x.go('owe'); await x.page.waitForSelector('.sp-err'); assert.deepEqual(await B.look(x.page), []); assert.equal(await x.page.locator('.calm-note [data-owe="retry"]').innerText(), 'حاول مرة أخرى'); assert.match(await x.page.locator('.sp-err').innerText(), /ليس لديك صلاحية/); assert.equal(await x.page.locator('[data-owed]').count(), 0); await x.page.close();
    }
    console.log('owe-overview-dom: PASS');
  } finally { await br.close(); }
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
