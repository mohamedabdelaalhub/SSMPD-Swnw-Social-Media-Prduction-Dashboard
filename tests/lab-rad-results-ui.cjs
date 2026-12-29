// Laboratory and radiology, part 2, in the real page at 390 and 1280: the lab manager adds an indicator and a range, a value without a range says so and has no flag,
// a critical value opens the notice at once and holds the approval, the maker sees no approval button, the manager approves, returns, and a correction shows the old version.
const assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs'), { boot, scene, ZM } = require('./helpers/lab-rad-db.cjs'), { open } = require('./helpers/lab-rad-page.cjs');
(async () => {
  const browser = await chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, args: ['--no-sandbox'] });
  try {
    for (const width of [390, 1280]) {
      const db = await boot({ clock: true, parts: 2 }); await db.at('2026-12-29T10:30'); await scene(db);
      await db.received(6, 'F-002', { source: 'emergency' }); await db.received(5, 'F-002', { source: 'inpatient' }); await db.received(7, 'F-001'); await db.at('2026-12-29T11:20');
      // the lab manager's page
      await db.as('manager'); let p = await open(browser, width, db); await p.go('setup'); await p.$('.lrd [data-id="tests"]').click(); await p.inRow('تحليل تجريبي أ', 'المؤشرات والمدى'); await p.$('.lrd', { hasText: 'لا توجد مؤشرات لهذا الفحص' }).waitFor();
      const addA = async (n, u) => { await p.$('.lrd .foot button').click(); await p.fill('name', n); await p.chip('رقم'); await p.fill('unit', u); await p.press('إضافة المؤشر'); await p.closed(); };
      await addA('مؤشر تجريبي 1', 'وحدة'); await addA('مؤشر تجريبي 2', 'وحدة'); assert.match(await p.txt('.lrd [data-body]'), /لا يوجد مدى مرجعي مسجل. النتيجة تُحفظ دون حكم عليها/); await p.check('3-ranges-empty');
      await p.$('.lrd button', { hasText: 'تسجيل مدى' }).first().click(); await p.press('حفظ المدى'); await p.err(/اختر النوع/); await p.chip('الكل'); await p.fill('low', '20'); await p.fill('high', '10'); await p.press('حفظ المدى'); await p.err(/ترتيب الحدود/); await p.fill('low', '10'); await p.fill('high', '20'); await p.fill('crit_high', '80'); await p.check('3a-range'); await p.press('حفظ المدى'); await p.closed();
      assert.match(await p.txt('.lrd .rw'), /كل الأعمار.*من 10 إلى 20.*80 أو أكثر/); await p.$('.lrd .rw button', { hasText: 'تغيير' }).click(); await p.fill('high', '22'); await p.fill('reason', 'مراجعة تجريبية'); await p.press('حفظ المدى'); await p.closed(); await p.$('.lrd button', { hasText: 'السجل' }).click(); assert.match(await p.dlg.innerText(), /مراجعة تجريبية/); await p.check('3b-range-history'); await p.back(); await p.check('3-ranges');
      await p.$('.lrd .calm-top [data-a="back"]').click(); await p.$('.lrd .rw', { hasText: 'تحليل تجريبي أ' }).waitFor(); assert.deepEqual(p.errors, []); await p.ctx.close();
      // the technician
      await db.as('tech1'); p = await open(browser, width, db); await p.go('lab', 'النتائج'); assert.match(await p.txt('.lrd .calm-hero'), /بانتظار النتيجة شرح 2 وحدة كيمياء/); await p.inRow('مريض تجريبي 6', 'إدخال النتيجة'); await p.dlg.locator('.val').first().waitFor();
      assert.match(await p.dlg.innerText(), /المدى المرجعي: من 10 إلى 22 · الحد الحرج: 80 أو أكثر/); assert.match(await p.dlg.innerText(), /لا يوجد مدى مرجعي مسجل/); await p.press('حفظ النتيجة'); await p.err(/اختر الجهاز/); await p.chip('جهاز تجريبي 1'); await p.dlg.locator('.val input').nth(0).fill('90'); await p.dlg.locator('.val input').nth(1).fill('24'); await p.check('4a-enter'); await p.press('حفظ النتيجة');
      await p.dlg.locator('text=تبليغ قيمة حرجة').first().waitFor(); assert.match(await p.dlg.innerText(), /مؤشر تجريبي 1[\s\S]*90 وحدة/); await p.press('إلغاء'); assert.match(await p.txt('.lrd .calm-note'), /قيمة حرجة لم يُبلَّغ بها أحد مريض تجريبي 6/); await p.check('4-worklist');
      await p.inRow('مريض تجريبي 6', 'عرض النتيجة'); const t = await p.dlg.locator('.tb tbody tr').allInnerTexts(); assert.match(t[0], /90 وحدة[\s\S]*من 10 إلى 22[\s\S]*قيمة حرجة/); assert.match(t[1], /24 وحدة[\s\S]*لا يوجد مدى مرجعي مسجل[\s\S]*—/); assert(!/مرتفع|منخفض|ضمن/.test(t[1]), 'no judgement without a range'); await p.back();
      // the manager cannot approve before the notice
      await db.as('manager'); let m = await open(browser, width, db); await m.go('lab', 'النتائج'); assert.equal(await m.$('.lrd .rw', { hasText: 'مريض تجريبي 6' }).locator('button', { hasText: 'مراجعة واعتماد' }).count(), 0); await m.ctx.close();
      await db.as('tech1'); await p.inRow('مريض تجريبي 6', 'توثيق التبليغ'); await p.fill('told_name', 'د. تجريبي 1'); await p.press('حفظ التبليغ'); await p.err(/أعاد قراءة/); await p.chip('الطبيب المعالج'); await p.chip('هاتف'); await p.chip('نعم', 'read_back'); await p.check('4b-critical'); await p.press('حفظ التبليغ'); await p.closed(); assert.equal(await p.$('.lrd .calm-note.no').count(), 0);
      assert.equal(await p.$('.lrd button', { hasText: 'مراجعة واعتماد' }).count(), 0, 'the technician has no approval'); await p.inRow('مريض تجريبي 5', 'إدخال النتيجة'); await p.chip('يدوي'); await p.dlg.locator('.val input').nth(0).fill('15'); await p.dlg.locator('.val [data-a="skip"]').nth(1).click(); await p.press('حفظ النتيجة'); await p.closed(); assert.deepEqual(p.errors, []); await p.ctx.close();
      // the manager: review, return, approve
      await db.as('manager'); p = await open(browser, width, db); await p.go('lab', 'النتائج'); await p.inRow('مريض تجريبي 6', 'مراجعة واعتماد'); assert.match(await p.dlg.innerText(), /أُبلغ د. تجريبي 1 \(الطبيب المعالج\)/); await p.check('4c-approve'); await p.press('اعتماد النتيجة'); await p.closed();
      await p.inRow('مريض تجريبي 5', 'مراجعة واعتماد'); await p.press('إرجاع للفني'); await p.press('تأكيد الإرجاع'); await p.err(/سبب الإرجاع/); await p.fill('reason', 'أعد القياس'); await p.press('تأكيد الإرجاع'); await p.closed(); assert.match(await p.$('.lrd .rw', { hasText: 'مريض تجريبي 5' }).innerText(), /أُرجعت للفني[\s\S]*أعد القياس/);
      // the correction by the manager is approved by another manager; the old version stays on the screen
      await p.inRow('مريض تجريبي 6', 'عرض النتيجة'); await p.press('تسجيل تصحيح'); await p.dlg.locator('.val input').nth(0).fill('19'); await p.press('حفظ التصحيح'); await p.err(/سبب التصحيح/); await p.fill('reason', 'خطأ في نقل القيمة'); await p.press('حفظ التصحيح'); await p.closed(); assert.match(await p.$('.lrd .rw', { hasText: 'مريض تجريبي 6' }).innerText(), /تصحيح بانتظار الاعتماد[\s\S]*شخص غير من أدخلها/); assert.deepEqual(p.errors, []); await p.ctx.close();
      await db.as('manager2'); p = await open(browser, width, db); await p.go('lab', 'النتائج'); await p.inRow('مريض تجريبي 6', 'مراجعة واعتماد'); await p.press('اعتماد النتيجة'); await p.closed(); await p.inRow('مريض تجريبي 6', 'عرض النتيجة'); assert.match(await p.dlg.innerText(), /19 وحدة[\s\S]*سبب التصحيح: خطأ في نقل القيمة[\s\S]*النسخة 1[\s\S]*90 وحدة/); await p.check('4d-corrected'); await p.back();
      assert.deepEqual(p.errors, []); await p.ctx.close(); console.log(width + ' ok');
    }
    console.log('lab-rad-results-ui: ok'); await browser.close(); process.exit(0);
  } catch (e) { await browser.close(); throw e; }
})().catch(e => { console.error(e); process.exit(1); });
