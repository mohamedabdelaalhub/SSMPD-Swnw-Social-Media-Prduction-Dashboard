// ci:fast
// «حركة المخازن»، «الهالك»، «صلاحية الأدوية» (staff request 63, 20261227190000) in a real browser at 1280, 390 and 360, opened from the real «تشغيل اليوم — التمريض» with invented answers.
// Every button is pressed (rule 9), → and ✕ close every screen and window (rule 10), nothing of the nursing screen went away (rule 11), search by typing (rule 12), the empty states,
// an error with a way out, the file is loaded on the first press only, a plain nurse has no button, no price on any screen, and the one fixed look.
const assert = require('node:assert/strict'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs'), F = require('./fixtures/head-nurse-stores.cjs');
const SHOTS = process.env.SHOTS, NEW = ['stmoves', 'stwaste', 'stexpiry'], FILE = '/assets/js/inventory/inventory-nursing-stores.js';
// one filled button at most and none outside a window, words without a coloured background, six text sizes, one tint, one number of 28, nothing cut, buttons of 44
const look = page => page.evaluate(() => {
  const root = document.querySelector('[data-ns-screen]'), all = [root, ...root.querySelectorAll('*')].filter(e => e.getClientRects().length), cs = e => getComputedStyle(e), bad = [], plain = ['rgba(0, 0, 0, 0)', 'rgb(255, 255, 255)'];
  const filled = all.filter(e => e.matches('button') && cs(e).backgroundColor === 'rgb(15, 54, 157)'); if (filled.length > 1 || filled.some(e => !e.closest('dialog'))) bad.push('filled: ' + filled.map(e => e.textContent));
  all.forEach(e => { const s = cs(e); if (!filled.includes(e) && !plain.includes(s.backgroundColor)) bad.push('background ' + e.className + ' ' + s.backgroundColor);
    if ([...e.childNodes].some(x => x.nodeType === 3 && x.textContent.trim()) && !['12px', '13px', '14px', '16px', '20px', '28px'].includes(s.fontSize)) bad.push('size ' + s.fontSize + ' ' + e.textContent.slice(0, 20));
    if (e.scrollWidth > e.clientWidth + 1 && e.clientWidth && s.display !== 'inline' && !e.matches('input,select')) bad.push('cut: ' + e.className + ' ' + e.textContent.slice(0, 24)); });
  all.filter(e => e.matches('h2,h3,h4') && cs(e).color !== 'rgb(22, 33, 46)').forEach(e => bad.push('heading colour ' + e.textContent));
  all.filter(e => e.matches('button') && e.getBoundingClientRect().height < 44).forEach(e => bad.push('small button: ' + e.textContent));
  if (all.filter(e => cs(e).fontSize === '28px').length > 1) bad.push('two big numbers'); if (all.filter(e => e.matches('.calm-note')).length > 1) bad.push('two tints');
  const h = root.querySelector('h2').getBoundingClientRect(), x = s => root.querySelector('.calm-top [data-ns="' + s + '"]').getBoundingClientRect(); if (x('back').left < h.left || x('close').right > h.left) bad.push('→ is not on the right, or ✕ is not on the left');
  if (document.scrollingElement.scrollWidth > innerWidth + 1) bad.push('sideways scroll'); if (/[٠-٩]/.test(root.innerText)) bad.push('Arabic digits'); if (/ج\.م|سعر |تكلفة|undefined|null|NaN/.test(root.innerText)) bad.push('money or a hole in the text');
  return [...new Set(bad)];
});
(async () => {
  const br = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [1280, 390, 360]) {
      const { page, errors, calls, asked, answer, go } = await F.open(br, { width, roles: ['head_nursing'], scale: SHOTS ? 2 : 1 });
      const txt = s => page.locator(s).first().innerText(), box = k => page.locator('[data-box="' + k + '"]'), shot = async n => { if (SHOTS && width !== 360) await page.screenshot({ path: path.join(SHOTS, n + '-' + width + '.png'), fullPage: true }); };
      const fine = async what => { await page.mouse.move(0, 0); await page.waitForTimeout(250); assert.deepEqual(await look(page), [], what + ' at ' + width); }, press = async (k, v) => page.click('[data-ns="' + k + '"]' + (v != null ? '[data-v="' + v + '"]' : ''));
      const closed = () => page.waitForSelector('.ns dialog', { state: 'detached' }), home = () => page.waitForSelector('[data-nh]');
      // the way in: three buttons in front, and the file comes with the first press
      assert.deepEqual(await page.locator('[data-nh-stores] [data-act]').evaluateAll(a => a.map(b => b.dataset.act)), NEW); assert.ok(!asked.includes(FILE), 'not loaded before it is asked for');
      for (const k of ['vitals', 'kit']) assert.equal(await page.locator('[data-act="' + k + '"]').count(), 1, k + ' is still there');

      // حركة المخازن
      await go('stmoves'); assert.ok(asked.includes(FILE)); assert.deepEqual(calls, [['moves', { from: F.TODAY, to: F.TODAY }]]); await fine('moves'); await shot('A-moves');
      assert.match(await txt('.calm-hero'), /31 من 38[\s\S]*7 خدمات لسه ما اتسجلتش/); assert.match(await txt('[data-sec="dental"]'), /أسنان\s+19\s+2\s+7\s+3/); assert.match(await txt('[data-sec="physio"]'), /كامل/); assert.match(await txt('.ns-t tfoot'), /59\s+3\s+31\s+7/);
      assert.match(await box('late').innerText(), /ممرضة تجربة 3 ناقص 3[\s\S]*3 من 6[\s\S]*آخر تسجيل 10:05 ص/); assert.match(await box('full').innerText(), /ممرضة تجربة 1 كامل[\s\S]*8 من 8[\s\S]*ممرضة تجربة 7[\s\S]*مرتين/);
      assert.equal(await box('moves').locator('.ns-r').count(), 4); await box('moves').locator('[data-ns="more"]').click(); assert.equal(await box('moves').locator('.ns-r').count(), 7); assert.match(await box('moves').innerText(), /كريم تجربة نقل[\s\S]*من مخزن التمريض لـ مخزن التجميل/);
      await box('late').locator('[data-ns="services"]').first().click(); await page.waitForSelector('.ns dialog[open]'); assert.equal(await page.locator('.ns dialog .ns-r').count(), 3); await fine('the services of a nurse'); await shot('A2-services'); await page.click('.calm-dlg-h [data-ns] >> nth=1'); await closed();
      await press('step', 'physio'); assert.match(await txt('.calm-hero'), /9 من 9[\s\S]*كل الخدمات متسجلة/); assert.match(await box('late').innerText(), /كله متسجل/); assert.equal(await box('moves').locator('.ns-r').count(), 1); await press('step', 'all');
      for (const out of ['.calm-dlg-h [data-ns] >> nth=0', '.calm-dlg-h [data-ns] >> nth=1', 'Escape']) { await press('how'); assert.match(await txt('.ns dialog'), /مين نفّذ الخدمة/); await fine('how'); if (out === 'Escape') await page.keyboard.press(out); else await page.click(out); await closed(); }
      // the period: a ready one, a wrong one, too long, and back
      await press('filter'); await fine('the period'); await shot('A3-period'); await page.click('.ns-ch button >> nth=1'); await page.click('.ns dialog [type="submit"]'); await page.waitForFunction(() => /امبارح/.test(document.querySelector('.calm-top').innerText)); assert.deepEqual(calls.pop(), ['moves', { from: F.move(-1), to: F.move(-1) }]);
      await press('filter'); await page.fill('.ns [name="from"]', '2026-12-28'); await page.fill('.ns [name="to"]', '2026-12-27'); await page.click('.ns dialog [type="submit"]'); assert.match(await txt('[data-ns-err]'), /بعد النهاية/); await page.fill('.ns [name="from"]', '2026-01-01'); await page.click('.ns dialog [type="submit"]'); assert.match(await txt('[data-ns-err]'), /3 شهور/);
      await press('clear'); await closed(); await page.waitForFunction(() => /النهارده/.test(document.querySelector('.calm-top').innerText)); await press('back'); await home(); assert.equal(await page.locator('[data-ns-screen]').count(), 0);

      // الهالك
      await go('stwaste'); assert.deepEqual(calls.pop(), ['waste', { from: '2026-12-01', to: F.TODAY }], 'this month'); await fine('waste'); await shot('C-waste');
      assert.match(await txt('.calm-top'), /ديسمبر/); assert.match(await txt('.calm-hero'), /7 مرات[\s\S]*الصلاحية انتهت \(مرتين\)/); assert.match(await box('rows').locator('.ns-r').first().innerText(), /جوانتي تجربة\s+2 حتة\s+السبب: العلبة اتقطعت\s+ممرضة تجربة 3 · أسنان · 27\/12 11:10 ص\s+مخزن الأسنان/);
      await page.fill('[data-ns-q]', 'ممرضه تجربه ٤'); assert.equal(await box('rows').locator('.ns-r').count(), 1); await page.fill('[data-ns-q]', 'zz'); assert.match(await box('rows').innerText(), /مفيش نتيجة/); await page.fill('[data-ns-q]', '');
      await press('step', 'dental'); assert.equal(await box('rows').locator('.ns-r').count(), 2); await press('step', 'all');
      await page.click('.ns-tools [data-ns="filter"]'); await fine('the filter'); await shot('C2-filter'); await page.selectOption('.ns [name="store"]', 'مخزن الأدوية'); await page.selectOption('.ns [name="section"]', 'general'); await page.click('.ns dialog [type="submit"]'); await closed();
      assert.equal(await box('rows').locator('.ns-r').count(), 2); assert.match(await txt('.ns-tools'), /فلترة \(1\)/); assert.equal(await page.getAttribute('[data-ns="step"][data-v="general"]', 'aria-pressed'), 'true'); await page.click('.ns-tools [data-ns="filter"]'); await press('clear'); await page.waitForFunction(() => document.querySelectorAll('[data-box="rows"] .ns-r').length === 7);
      await press('how'); assert.match(await txt('.ns dialog'), /المراجعة لما يسجله التمريض/); await page.keyboard.press('Escape'); await closed(); await press('close'); await home();

      // صلاحية الأدوية
      await go('stexpiry'); await fine('expiry'); await shot('F-medicine-expiry'); assert.match(await txt('[data-note]'), /4 تشغيلات هتنتهي خلال 3 شهور[\s\S]*أقربهم دواء تجربة 2، فاضل 16 يوم/); assert.match(await txt('.calm-hero'), /30 تشغيلة[\s\S]*2 من غير تاريخ/);
      assert.deepEqual(await page.locator('[data-box]').evaluateAll(a => a.map(b => b.dataset.box)), ['expired', 'soon', 'later', 'none'], 'expired first, no date alone'); assert.match(await box('expired').innerText(), /ما يتصرفش[\s\S]*3 علبة[\s\S]*انتهى 20\/12\/2026 · مخزن الأدوية · تشغيلة T-101/);
      assert.equal(await box('later').locator('.ns-r').count(), 3); await box('later').locator('[data-ns="more"]').click(); assert.equal(await box('later').locator('.ns-r').count(), 23); assert.match(await box('none').innerText(), /التاريخ اللي على العلبة[\s\S]*من غير رقم تشغيلة/);
      await page.click('[data-note] [data-ns="step"]'); assert.deepEqual(await page.locator('[data-box]').evaluateAll(a => a.map(b => b.dataset.box)), ['soon']); await press('step', 'none'); assert.equal(await box('none').locator('.ns-r').count(), 2); await press('step', 'all');
      await page.fill('[data-ns-q]', 'T-120'); assert.equal(await page.locator('.ns-r').count(), 1); await page.fill('[data-ns-q]', ''); await page.click('.ns-tools [data-ns="filter"]'); await page.selectOption('.ns [name="type"]', 'supply'); await page.click('.ns dialog [type="submit"]'); await closed(); assert.equal(await box('soon').locator('.ns-r').count(), 1); assert.equal(await box('expired').count(), 0);
      await press('how'); await fine('how, expiry'); assert.match(await txt('.ns dialog'), /لسه ينفع/); await page.click('.calm-dlg-h [data-ns] >> nth=0'); await closed(); await press('back'); await home();

      // nothing there: it says what is missing and what to do
      Object.assign(answer, F.NONE);
      await go('stmoves'); assert.match(await txt('[data-empty]'), /مفيش تسجيل لحد دلوقتي[\s\S]*تنفيذ وتسجيل المستلزمات/); await fine('no moves'); await shot('empty-moves'); await press('how'); await page.keyboard.press('Escape'); await closed(); await press('close'); await home();
      await go('stwaste'); assert.match(await txt('[data-empty]'), /لسه ما اتسجلش هالك ولا مرة[\s\S]*تسجيل هالك/); await fine('no waste'); await shot('empty-waste'); await press('close'); await home();
      await go('stexpiry'); assert.match(await txt('[data-empty]'), /مفيش رصيد/); await fine('no stock'); await press('close'); await home();
      // refused, then no connection, then again; text stays text
      answer.waste = () => { throw Error('الشاشة دي لرئيس التمريض والمدير العام'); }; await go('stwaste'); assert.match(await txt('[role="alert"]'), /لرئيس التمريض/); await fine('refused');
      answer.waste = () => { throw Error('Failed to fetch'); }; await press('retry'); await page.waitForFunction(() => /النت اتقطع/.test(document.querySelector('.ns').innerText));
      answer.waste = p => { const v = F.waste(p); v.rows[0].reason = '<img src=x onerror=alert(1)>'; return v; }; await press('retry'); await page.waitForSelector('[data-box="rows"]'); assert.equal(await page.locator('.ns img').count(), 0); await press('close'); await home();
      assert.deepEqual(errors, []); await page.close();
    }
    for (const [roles, n] of [[['nursing'], 0], [['doctor_assistant'], 0], [['nursing', 'head_nursing'], 3], [['general_manager'], 3], [['super_admin'], 3]]) {
      const { page } = await F.open(br, { width: 390, roles }); assert.equal(await page.locator('[data-nh-stores] [data-act]').count(), n, roles.join()); assert.equal(await page.locator('[data-act^="st"]').count(), n); await page.close();
    }
    console.log('PASS head nurse stores screens: 1280 / 390 / 360, every button, → and ✕, search, periods, empty states, errors, roles, lazy file, the one look');
  } finally { await br.close(); }
})().catch(e => { console.error(e); process.exit(1); });
