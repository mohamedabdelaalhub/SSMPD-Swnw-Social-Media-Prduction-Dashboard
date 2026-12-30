// Laboratory and radiology, part 1, in the real page with the real migration behind it, at 390 and 1280: the tab does not exist while the module is off; the super admin
// opens a part, gives a duty and adds a test; a technician takes the doctor's request, draws, prints the label, receives by its number, and rejects with a reason.
const assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs'), { boot, scene, ZM, SONO, patient } = require('./helpers/lab-rad-db.cjs'), { open } = require('./helpers/lab-rad-page.cjs');
(async () => {
  const browser = await chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, args: ['--no-sandbox'] });
  try {
    for (const width of [390, 1280]) {
      const db = await boot({ clock: true, parts: 1 }); await db.at('2026-12-29T11:00');
      // off: nobody has the tab, and nothing but the one question is asked
      await db.as('owner'); let p = await open(browser, width, db, { role: 'super_admin' }); assert.equal(await p.page.evaluate(() => window.SSMPDBranchScope.tabAllowed('lab_radiology')), false); assert.equal(await p.$('[data-goto="lab_radiology"]').count(), 0); assert.deepEqual([...new Set(p.calls)], ['lab_rad_branches']); assert.equal(await p.page.evaluate(() => !!window.SSMPDLabRad), false); await p.ctx.close();
      // on: the owner opens a part, adds a technician and a test
      await db.exec(`update lab_rad.settings set enabled = true where branch_id = '${ZM}'`); p = await open(browser, width, db, { role: 'super_admin' });
      await p.go('setup'); await p.$('.lrd [data-id="lab_on"]').click(); await p.press('فتح'); await p.closed(); assert.match(await p.txt('.lrd [data-id="lab_on"]'), /مفتوح/); await p.$('.lrd button', { hasText: 'إضافة موظف' }).click(); await p.press('إضافة الموظف'); await p.err(/اختر الدور/);
      await p.dlg.locator('[data-f="admin_id"]').selectOption({ label: 'فني تجريبي 1' }); await p.chip('فني المعمل'); await p.check('1-setup-staff'); await p.press('إضافة الموظف'); await p.closed(); await p.check('1-setup');
      await p.$('.lrd [data-id="tests"]').click(); await p.$('.lrd .foot button').click(); await p.chip('معمل'); await p.fill('name', 'تحليل من الشاشة'); await p.fill('code', 'F-100'); await p.fill('tube', 'أنبوبة تجريبية 4'); await p.dlg.locator('[data-f="lab_unit"]').selectOption('chemistry'); await p.check('1-setup-test'); await p.press('حفظ الفحص'); await p.closed(); assert.match(await p.txt('.lrd .rw'), /تحليل من الشاشة/); await p.$('.lrd [data-a="back"]').click(); assert.match(await p.txt('.lrd [data-id="tests"]'), /1/);
      assert.deepEqual(p.errors, []); await p.ctx.close();
      // the technician
      await scene(db); await db.exec(`insert into public.patient_lab_requests(patient_id, doctor_name, tests, others_text) values ('${patient(2)}', 'د. تجريبي 1', '["CBC","تحليل غير موجود"]', '')`); await db.at('2026-12-29T11:10');
      await db.as('tech1'); await db.order(1, 'F-002'); const s4 = await db.order(4, 'F-004', { source: 'inpatient' }); await db.sample('collect', { id: s4 }); await db.received(5, 'F-003', { source: 'emergency' }); await db.at('2026-12-29T11:30');
      p = await open(browser, width, db); await p.go('lab'); assert.match(await p.txt('.lrd .calm-hero'), /بانتظار السحب شرح 1 .*1 تم السحب 1 مستلمة اليوم 0 مرفوضة اليوم/); assert.match(await p.txt('[data-setup-mode]'), /تجريبيين فقط/); await p.check('2-samples');
      assert(!/السداد|ج\.م/.test(await p.$('.lrd').innerText()), 'nothing is said about payment before its draft answers');
      await p.inRow('مريض تجريبي 2', 'تسجيل الطلب'); assert.match(await p.dlg.innerText(), /تحليل غير موجود/); assert.equal(await p.dlg.locator('[data-f="not_done"]').inputValue(), 'تحليل غير موجود'); assert.equal(await p.dlg.locator('[data-ch="tests"] [aria-pressed=true]').innerText(), 'صورة دم تجريبية', 'the request found its test by the registered name');
      await p.press('حفظ الطلب'); await p.err(/المصدر/); await p.chip('العيادات'); await p.chip('نقدي'); await p.check('2a-doctor-request'); await p.press('حفظ الطلب'); await p.closed(); assert.match(await p.txt('.lrd .calm-hero'), /شرح 2/);
      await p.inRow('مريض تجريبي 2', 'تم السحب'); await p.press('تم السحب'); await p.dlg.locator('.label').waitFor(); assert.match(await p.dlg.innerText(), /ZM-S00000\d/); await p.check('2b-label'); await p.press('طباعة الملصق'); await p.page.waitForSelector('[data-lab-print]', { state: 'attached' }); await p.press('إغلاق');
      const code = (await db.q(`select code from lab_rad.samples s join lab_rad.orders o on o.id = s.order_id where o.patient_id = '${patient(2)}'`))[0].code;
      await p.inRow('مريض تجريبي 2', 'استلام بالمعمل'); await p.fill('code', 'ZM-S999999'); await p.press('تأكيد الاستلام'); await p.err(/لا يطابق/); assert.equal(await p.dlg.locator('[data-f="code"]').inputValue(), 'ZM-S999999', 'what was typed stays'); await p.fill('code', code); await p.press('تأكيد الاستلام'); await p.closed();
      await p.inRow('مريض تجريبي 4', 'رفض العينة'); await p.press('تأكيد الرفض'); await p.err(/سبب الرفض/); await p.chip('كمية غير كافية'); await p.chip('نعم'); await p.check('2c-reject'); await p.press('تأكيد الرفض'); await p.closed(); assert.match((await p.$('.lrd .rw', { hasText: 'مريض تجريبي 4' }).innerText()).replace(/\s+/g, ' '), /مرفوضة.*كمية غير كافية.*إعادة السحب/);
      await p.$('.lrd .foot button').click(); await p.fill('pq', 'ZM-P-0009'); await p.dlg.locator('.hits button').first().click(); assert.equal(await p.dlg.locator('[data-f="age_value"]').inputValue(), '39'); await p.chip('تحليل تجريبي أ'); await p.chip('الطوارئ'); await p.chip('تأمين'); await p.check('2d-order'); await p.press('حفظ الطلب'); await p.closed(); assert.match(await p.txt('.lrd .rw >> nth=0'), /مريض تجريبي 9.*طوارئ/, 'emergency first');
      await p.$('.lrd [data-a="more"]').click(); assert.equal(await p.dlg.locator('button', { hasText: 'إعداد' }).count(), 0, 'no setup for a technician'); await p.press('سجل التعديلات'); await p.dlg.locator('text=رفض عينة').first().waitFor(); await p.check('2e-log'); await p.press('رجوع');
      await p.$('.lrd [data-a="close"]').click(); await p.page.waitForTimeout(200); assert.equal(await p.$('.lrd').count(), 0); assert.deepEqual(p.errors, []); await p.ctx.close();
      // the clinics picked: no tab
      p = await open(browser, width, db, { active: SONO }); assert.equal(await p.$('[data-goto="lab_radiology"]').count(), 0); await p.page.evaluate(() => window.SSMPDGotoTab('lab_radiology')); await p.page.waitForTimeout(200); assert.equal(await p.$('.lrd').count(), 0); await p.ctx.close();
      console.log(width + ' ok');
    }
    console.log('lab-rad-samples-ui: ok'); await browser.close(); process.exit(0);
  } catch (e) { await browser.close(); throw e; }
})().catch(e => { console.error(e); process.exit(1); });
