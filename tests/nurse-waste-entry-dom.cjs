// ci:fast
// «سجّل هالك» and its review in «الهالك» (20261228120000) in a real browser at 1280, 390 and 360, opened from the real «تشغيل اليوم — التمريض» with invented answers.
// Every button is pressed (rule 9), → and ✕ close every screen and window (rule 10), the item by typing (rule 12), who has the button, each refused form, a cut connection with the
// same token, the empty shelf, the review: «اتراجع», «غلط» with a reason and a part, a manager who only looks, a server without the function, no price, and the one fixed look.
const assert = require('node:assert/strict'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs'), F = require('./fixtures/head-nurse-stores.cjs');
const SHOTS = process.env.SHOTS, FILE = '/assets/js/inventory/nurse-waste.js';
const look = page => page.evaluate(() => {
  const root = document.querySelector('[data-ns-screen],[data-nw-screen]'), all = [root, ...root.querySelectorAll('*')].filter(e => e.getClientRects().length), cs = e => getComputedStyle(e), bad = [], plain = ['rgba(0, 0, 0, 0)', 'rgb(255, 255, 255)', 'rgb(246, 247, 249)' /* --calm-sunk: the search box */];
  const filled = all.filter(e => e.matches('button') && cs(e).backgroundColor === 'rgb(15, 54, 157)'); if (filled.length > 1 || filled.some(e => !e.closest('dialog,.nw-f'))) bad.push('filled: ' + filled.map(e => e.textContent));
  all.forEach(e => { const s = cs(e); if (!filled.includes(e) && !plain.includes(s.backgroundColor)) bad.push('background ' + e.className + ' ' + s.backgroundColor);
    if ([...e.childNodes].some(x => x.nodeType === 3 && x.textContent.trim()) && !['12px', '13px', '14px', '16px', '20px', '28px'].includes(s.fontSize)) bad.push('size ' + s.fontSize + ' ' + e.textContent.slice(0, 20));
    if (e.scrollWidth > e.clientWidth + 1 && e.clientWidth && s.display !== 'inline' && !e.matches('input,select')) bad.push('cut: ' + e.className + ' ' + e.textContent.slice(0, 24)); });
  all.filter(e => e.matches('h2,h3,h4') && cs(e).color !== 'rgb(22, 33, 46)').forEach(e => bad.push('heading colour ' + e.textContent));
  all.filter(e => e.matches('button') && e.getBoundingClientRect().height < 44).forEach(e => bad.push('small button: ' + e.textContent));
  if (all.filter(e => cs(e).fontSize === '28px').length > 1) bad.push('two big numbers'); if (all.filter(e => e.matches('.calm-note')).length > 1) bad.push('two tints');
  const h = root.querySelector('h2').getBoundingClientRect(), x = s => root.querySelector('.calm-top :is([data-ns="' + s + '"],[data-nw="' + s + '"])').getBoundingClientRect(); if (x('back').left < h.left || x('close').right > h.left) bad.push('→ is not on the right, or ✕ is not on the left');
  if (document.scrollingElement.scrollWidth > innerWidth + 1) bad.push('sideways scroll'); if (/[٠-٩]/.test(root.innerText)) bad.push('Arabic digits'); if (/ج\.م|سعر |تكلفة|undefined|null|NaN/.test(root.innerText)) bad.push('money or a hole in the text');
  return [...new Set(bad)];
});
(async () => {
  const br = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [1280, 390, 360]) {
      const mk = async (roles, answer) => {
        const x = await F.open(br, { width, roles, answer, scale: SHOTS ? 2 : 1 }), { page } = x;
        return { ...x, txt: s => page.locator(s).first().innerText(), shot: async n => { if (SHOTS && width !== 360) await page.screenshot({ path: path.join(SHOTS, n + '-' + width + '.png'), fullPage: true }); },
          fine: async what => { await page.mouse.move(0, 0); await page.waitForTimeout(250); assert.deepEqual(await look(page), [], what + ' at ' + width); }, home: () => page.waitForSelector('[data-nh]'),
          enter: async () => { await page.click('[data-act="nurwaste"]'); await page.waitForSelector('[data-nw-screen] :is([data-box],.calm-note)'); }, last: a => x.nurse.filter(c => c[0] === a).pop() };
      };
      { // the nurse
        const { page, errors, nurse, asked, answer, txt, shot, fine, home, enter, last } = await mk(['nursing'], { nurse: F.nurseWaste() });
        const nw = (k, v) => page.click('[data-nw="' + k + '"]' + (v ? '[data-v="' + v + '"]' : '')), err = () => txt('[data-nw-err]'), send = () => page.click('.nw-f [type="submit"]'), qty = () => page.inputValue('[name="qty"]');
        assert.equal(await page.locator('[data-act="vitals"]').count(), 1, 'what was there is there'); assert.ok(!asked.includes(FILE), 'not loaded before it is asked for');
        await enter(); assert.ok(asked.includes(FILE)); await fine('the entry'); assert.match(await txt('[data-box="mine"]'), /بنج تجربة مستني مراجعة[\s\S]*النهارده 9:35 ص[\s\S]*شاش معقم تجربة اتراجع[\s\S]*جل تجربة غلط[\s\S]*22\/12 4:40 م[\s\S]*رجع للمخزن 1 عبوة · الرد: العبوة لسه سليمة/);
        await send(); assert.match(await err(), /اختار الصنف/);
        await page.click('[name="q"]'); assert.equal(await page.locator('.nw-opts button').count(), 8); assert.match(await txt('.nw-opts'), /و5 كمان/); await page.keyboard.press('Escape'); assert.equal(await page.locator('.nw-opts:visible').count(), 0);
        await page.fill('[name="q"]', 'zz'); assert.match(await txt('.nw-opts'), /مفيش صنف/); await page.fill('[name="q"]', 'بنج'); assert.deepEqual(await page.locator('.nw-opts button span').allInnerTexts(), ['متاح 9 أمبول · مخزن الأسنان', 'متاح 40 أمبول · مخزن الأدوية'], 'the same item in two stores'); await fine('the list'); await shot('E2-pick');
        await nw('pick', 's1|i2'); assert.match(await txt('[data-nw-left]'), /متاح 9 أمبول في مخزن الأسنان/); assert.equal(await page.locator('[name="lot"] option').count(), 3); assert.match(await txt('[name="lot"]'), /تلقائي[\s\S]*T-101 · انتهت 20\/12\/2026 · متاح 2[\s\S]*T-114 · تنتهي 10\/06\/2027 · متاح 7/);
        await page.selectOption('[name="lot"]', 'l1'); assert.match(await txt('[data-nw-left]'), /متاح 2 أمبول/); await nw('plus'); await nw('plus'); assert.equal(await qty(), '2', 'never above the batch'); await nw('less'); assert.equal(await qty(), '1'); await nw('less'); assert.equal(await qty(), '1', 'never zero');
        await page.fill('[name="qty"]', '3'); await send(); assert.match(await err(), /المتاح 2 أمبول بس/); await page.fill('[name="qty"]', '0'); await send(); assert.match(await err(), /أكبر من صفر/); await page.fill('[name="qty"]', '٢'); assert.equal(await qty(), '2', 'English digits'); await send(); assert.match(await err(), /اختار السبب/);
        await nw('why', 'other'); assert.match(await txt('[data-nw-note]'), /اكتب السبب/); await send(); assert.match(await err(), /اكتب السبب/); await fine('a missing reason'); await shot('E2-batch'); assert.equal(nurse.filter(c => c[0] === 'save').length, 0, 'nothing was sent yet');
        await nw('why', 'expired'); assert.match(await txt('[data-nw-note]'), /اختياري/); await send(); await page.waitForFunction(() => window.toasts.length === 1); let s = last('save')[1];
        assert.deepEqual({ ...s, token: 0 }, { token: 0, store: 's1', item: 'i2', lot: 'l1', quantity: 2, reason: 'expired', note: '' }); await page.waitForFunction(() => document.querySelector('[data-box="mine"] h3').innerText.includes('4')); assert.equal(await page.inputValue('[name="q"]'), '', 'a clean form');
        // the picture of the mock-up, then a cut connection: the same token, once
        await page.fill('[name="q"]', 'جوانتى'); await nw('pick', 's1|i1'); assert.equal(await page.locator('[name="lot"]').count(), 0, 'no batch, no question'); await nw('plus'); await nw('why', 'broken'); await page.fill('[name="note"]', 'العلبة اتقطعت'); await fine('filled in'); await shot('E2-nurse-waste');
        const real = answer.nurse; let cut = true; answer.nurse = a => { const v = real(a); if (a.p_action === 'save' && cut) { cut = false; throw Error('Failed to fetch'); } return v; };
        await send(); await page.waitForFunction(() => /النت اتقطع/.test(document.querySelector('[data-nw-err]').innerText)); assert.deepEqual([await page.inputValue('[name="note"]'), await qty()], ['العلبة اتقطعت', '2'], 'nothing typed is lost'); const t0 = last('save')[1].token; await send(); await page.waitForFunction(() => window.toasts.length === 2);
        assert.equal(last('save')[1].token, t0); assert.notEqual(t0, s.token); await page.fill('[name="q"]', 'جوانتي'); assert.match(await txt('.nw-opts'), /متاح 28 حتة/, 'taken once');
        // one batch is chosen alone, and typing again lets go of the item
        await page.fill('[name="q"]', 'شاش'); await nw('pick', 's1|i3'); assert.equal(await page.inputValue('[name="lot"]'), 'l3'); await nw('plus'); assert.equal(await qty(), '1.5'); await page.fill('[name="q"]', 'شا'); assert.equal(await page.locator('[name="lot"]').count(), 0); await page.click('.calm-top h2'); assert.equal(await page.locator('.nw-opts:visible').count(), 0); await nw('why', 'opened'); await send(); assert.match(await err(), /اختار الصنف/);
        await nw('back'); await home(); await enter(); await nw('close'); await home();
        answer.nurse = () => ({ today: F.TODAY, stores: [], mine: [] }); await enter(); assert.match(await txt('[data-empty]'), /مفيش مخزن متاح ليك/); assert.match(await txt('[data-box="mine"]'), /لسه ما سجلتش/); await fine('no store'); await nw('back'); await home();
        answer.nurse = () => ({ today: F.TODAY, stores: [{ id: 's1', name: 'مخزن', items: [] }], mine: [] }); await enter(); assert.match(await txt('[data-empty]'), /مفيش رصيد/); await nw('back'); await home();
        answer.nurse = () => { throw Error('Failed to fetch'); }; await enter(); assert.match(await txt('[role="alert"]'), /النت اتقطع/); await fine('an error');
        answer.nurse = () => ({ today: F.TODAY, stores: [{ id: 's1', name: '<img src=x>', items: [{ id: 'i', name: '<img src=x onerror=alert(1)>', unit: '<i>', quantity: 1, lots: [] }] }], mine: [] }); await nw('retry'); await page.click('[name="q"]'); assert.equal(await page.locator('.nw img').count(), 0); await nw('close'); await home();
        assert.deepEqual(errors, []); await page.close();
      }
      { // the head nurse
        const { page, errors, answer, txt, shot, fine, home, last, go } = await mk(['head_nursing'], { nurse: F.nurseWaste() }), ns = (k, v) => page.click('[data-ns="' + k + '"]' + (v ? '[data-v="' + v + '"]' : '')), closed = () => page.waitForSelector('.ns dialog', { state: 'detached' }), rows = page.locator('[data-box="rows"] .ns-r'), err = () => txt('.ns dialog [data-ns-err]');
        assert.equal(await page.locator('[data-act="nurwaste"]').count(), 1, 'she records too'); await go('stwaste'); assert.deepEqual(last('list'), ['list', { from: '2026-12-01', to: F.TODAY }]); await fine('waste'); await shot('C-waste');
        assert.match(await txt('[data-note]'), /2 هالك مستنيين مراجعتك[\s\S]*آخرهم من ممرضة تجربة 3، 11:10 ص[\s\S]*راجعهم/); assert.deepEqual(await rows.locator('h4').allInnerTexts(), ['جوانتي تجربة مستني مراجعة', 'بنج تجربة مستني مراجعة', 'شاش معقم تجربة اتراجع', 'دواء تجربة 1', 'جل تجربة غلط', 'دواء تجربة 7', 'كريم تجربة'], 'what the store recorded has no word'); assert.match(await rows.nth(4).innerText(), /رجع للمخزن 1 عبوة · الرد: العبوة لسه سليمة/);
        await rows.nth(1).locator('[data-ns="review"]').click(); assert.equal(await page.locator('.ns dialog .ns-r').count(), 1); assert.match(await txt('.ns dialog'), /تشغيلة T-114/); await page.click('.calm-dlg-h [data-ns] >> nth=1'); await closed();
        await page.click('[data-note] [data-ns="review"]'); assert.equal(await page.locator('.ns dialog .ns-r').count(), 2); await fine('the review'); await shot('C3-review');
        // «غلط»: a reason, never more, a part, and back out of it
        await ns('wrong', 'e1'); await fine('wrong'); await shot('C4-wrong'); await page.click('.ns dialog [type="submit"]'); assert.match(await err(), /سبب الغلط/); await page.fill('.ns [name="why"]', 'العلبة سليمة'); await page.fill('.ns [name="back"]', '3'); await page.click('.ns dialog [type="submit"]'); assert.match(await err(), /اللي اتسجل 2 حتة بس/); await page.fill('.ns [name="back"]', '0'); await page.click('.ns dialog [type="submit"]'); assert.match(await err(), /أكبر من صفر/);
        await page.click('.ns dialog .calm-btn.outline'); assert.equal(await page.locator('.ns dialog .ns-r').count(), 2, 'cancel goes back to the list'); await ns('wrong', 'e1'); await page.fill('.ns [name="why"]', 'العلبة سليمة'); await page.fill('.ns [name="back"]', '١'); await page.click('.ns dialog [type="submit"]'); await page.waitForFunction(() => window.toasts.length === 1);
        assert.deepEqual(last('wrong'), ['wrong', { id: 'e1', reason: 'العلبة سليمة', quantity: 1 }]); await page.waitForFunction(() => document.querySelectorAll('.ns dialog .ns-r').length === 1);
        // refused by the server: said in the window, and pressed again
        const real = answer.nurse; answer.nurse = a => { if (a.p_action === 'seen') throw Error('Failed to fetch'); return real(a); }; await ns('seen', 'e2'); await page.waitForFunction(() => /النت اتقطع/.test(document.querySelector('.ns dialog [data-ns-err]').innerText)); answer.nurse = real;
        await ns('seen', 'e2'); await page.waitForFunction(() => window.toasts.length === 2); await closed(); assert.equal(await page.locator('[data-note]').count(), 0, 'nothing waits'); assert.match(await rows.nth(0).innerText(), /غلط[\s\S]*رجع للمخزن 1 حتة · الرد: العلبة سليمة/); assert.match(await rows.nth(1).innerText(), /اتراجع/); assert.equal(await page.locator('[data-ns="review"]').count(), 0); await fine('after the review');
        await ns('close'); await home();
        // the server does not know the function yet: the list is what it was
        answer.nurse = () => { throw Error('Could not find the function'); }; await go('stwaste'); assert.equal(await rows.count(), 7); assert.equal(await page.locator('[data-box="rows"] .calm-word,[data-note]').count(), 0); await ns('back'); await home();
        assert.deepEqual(errors, []); await page.close();
      }
      { // a manager looks and does not decide
        const { page, errors, txt, fine, go } = await mk(['general_manager'], { nurse: F.nurseWaste({ can_review: false }) }); assert.equal(await page.locator('[data-act="nurwaste"]').count(), 0); await go('stwaste'); assert.match(await txt('[data-note]'), /مستنيين مراجعة رئيس التمريض[\s\S]*شوفهم/); assert.equal(await page.locator('[data-box="rows"] [data-ns="review"]').count(), 0);
        await page.click('[data-ns="review"]'); assert.equal(await page.locator('.ns dialog .ns-r').count(), 2); assert.equal(await page.locator('[data-ns="seen"],[data-ns="wrong"]').count(), 0); await fine('a manager'); await page.keyboard.press('Escape'); assert.deepEqual(errors, []); await page.close();
      }
    }
    for (const [roles, n] of [[['nursing'], 1], [['reception', 'nursing'], 1], [['doctor_assistant'], 0], [['super_admin'], 0]]) { const { page } = await F.open(br, { width: 390, roles }); assert.equal(await page.locator('[data-act="nurwaste"]').count(), n, roles.join()); await page.close(); }
    console.log('PASS nurse waste screens: 1280 / 390 / 360, entry, batches, refusals, one token, review, wrong with a reason, roles, → and ✕, the one look');
  } finally { await br.close(); }
})().catch(e => { console.error(e); process.exit(1); });
