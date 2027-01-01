// Laboratory and radiology, part 3, in the real page at 390 and 1280: an approved result is listed, printed, handed over with a name; a corrected report warns about the
// version that was already handed over, and the printed page carries both versions and says it is a trial.
const assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs'), { boot, scene, ZM } = require('./helpers/lab-rad-db.cjs'), { open } = require('./helpers/lab-rad-page.cjs');
(async () => {
  const browser = await chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, args: ['--no-sandbox'] });
  try {
    for (const width of [390, 1280]) {
      const db = await boot({ clock: true, parts: 3 }); await db.at('2026-12-29T10:00'); await scene(db); await db.as('manager');
      const R = (a, p) => db.rpc('lab_rad_ranges', { p_branch: ZM, p_action: a, p: { test_id: db.test['F-002'], ...p } }), act = (a, p) => db.rpc('lab_rad_result_act', { p_branch: ZM, p_action: a, p });
      const A = (await R('analyte', { name: 'مؤشر تجريبي 1', kind: 'number', unit: 'وحدة' })).analytes[0].id; await R('range', { analyte_id: A, sex: 'any', low: '10', high: '20' }); const B = (await R('analyte', { name: 'مؤشر تجريبي 2', kind: 'number', unit: 'وحدة' })).analytes[1].id;
      const done = async (i, a, b, reason) => { await db.as('tech1'); const v = await act('enter', { id: i, by_hand: true, reason, values: [{ analyte_id: A, value: a }, { analyte_id: B, value: b }] }); await db.as('manager'); await act('approve', { result_id: v.orders.find(o => o.id === i).result.id }); };
      const x7 = await db.received(7, 'F-002'), x8 = await db.received(8, 'F-002'); await db.at('2026-12-29T10:50'); await done(x7, '15', '<18'); await done(x8, '12', '30'); await db.as('tech1');
      let p = await open(browser, width, db); await p.go('lab', 'التقارير'); assert.match(await p.txt('.lrd .calm-hero'), /تقارير اعتُمدت اليوم شرح 2 .*0 سُلّم 2 لم يُسلَّم/); await p.inRow('مريض تجريبي 7', 'عرض التقرير'); assert.match(await p.dlg.innerText(), /أقل من 18 وحدة/); assert.match(await p.dlg.innerText(), /15 وحدة[\s\S]*من 10 إلى 20[\s\S]*ضمن المدى[\s\S]*لا يوجد مدى مرجعي مسجل/); await p.check('5a-report');
      await p.press('طباعة'); const f = async () => p.page.evaluate(() => [...document.querySelectorAll('[data-lab-print]')].pop().contentDocument.body.innerText); let t = await f(); assert.match(t, /زمزم/); assert.match(t, /تجربة أثناء التجهيز/); assert.match(t, /مدير معمل تجريبي 1/); assert(!/نسخة مصحَّحة|واتساب/.test(t)); await p.back();
      await p.inRow('مريض تجريبي 7', 'تسجيل التسليم'); await p.press('حفظ التسليم'); await p.err(/المستلم/); await p.chip('المريض'); await p.fill('name', 'مريض تجريبي 7'); await p.check('5b-give'); await p.press('حفظ التسليم'); await p.closed(); assert.match(await p.$('.lrd .rw', { hasText: 'مريض تجريبي 7' }).innerText(), /سُلّم[\s\S]*المريض · 10:50/); await p.check('5-reports');
      await done(x7, '25', '19', 'خطأ في نقل القيمة'); await db.as('tech1'); await p.$('.lrd [data-a="more"]').click(); await p.press('تحديث الشاشة'); await p.$('.lrd .calm-note').waitFor(); assert.match(await p.txt('.lrd .calm-note'), /مريض تجريبي 7 سُلّمت له نسخة قديمة/); assert.match(await p.$('.lrd .rw', { hasText: 'مريض تجريبي 7' }).innerText(), /النسخة 1 سُلّمت إلى مريض تجريبي 7/); await p.check('5c-old-version-given');
      await p.inRow('مريض تجريبي 7', 'عرض التقرير'); await p.press('طباعة'); t = await f(); assert.match(t, /نسخة مصحَّحة رقم 2. السبب: خطأ في نقل القيمة[\s\S]*النسخة السابقة رقم 1[\s\S]*15 وحدة/); await p.back();
      await p.$('.lrd [data-q-report]').fill('ZM-P-0008'); await p.page.waitForFunction(() => document.querySelectorAll('.lrd .rw').length === 1); assert.match(await p.txt('.lrd .rw'), /مريض تجريبي 8/); assert.equal(await p.page.evaluate(() => document.activeElement.hasAttribute('data-q-report')), true); await p.$('.lrd [data-q-report]').fill('لا أحد'); await p.$('.lrd .calm-empty').waitFor();
      assert.deepEqual(p.errors, []); await p.ctx.close(); console.log(width + ' ok');
    }
    console.log('lab-rad-reports-ui: ok'); await browser.close(); process.exit(0);
  } catch (e) { await browser.close(); throw e; }
})().catch(e => { console.error(e); process.exit(1); });
