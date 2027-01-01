// ci:fast
// «استهلاكي اليوم وأمس» (staff request 86) in a real browser at 1280, 390 and 360, opened from the real «تشغيل اليوم — التمريض» by a plain nurse, with invented answers:
// today and yesterday, the services without supplies, an empty day, an error with a way out, ✕ and → close it, no price, no sideways scroll, targets of 44. SHOTS=<dir> writes PNGs.
const assert = require('node:assert/strict'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs'), F = require('./fixtures/head-nurse-stores.cjs');
const SHOTS = process.env.SHOTS, at = (d, t) => d + 'T' + t + ':00+02:00', T = '2026-12-27', Y = '2026-12-26';
const DATA = { today: T, days: [
  { day: T, services: 5, items: [{ item: 'جوانتي تجربة', unit: 'قطعة', used: 6, wasted: 1 }, { item: 'شاش معقم تجربة باسم طويل للتأكد من عدم الخروج عن الشاشة', unit: 'علبة', used: 2.5, wasted: 0 }],
    moves: [{ at: at(T, '11:10'), kind: 'waste', item: 'جوانتي تجربة', unit: 'قطعة', quantity: 1, store: 'مخزن التمريض' }, { at: at(T, '10:40'), kind: 'issue', item: 'جوانتي تجربة', unit: 'قطعة', quantity: 6, store: 'مخزن التمريض' }],
    missing: [{ service: 'خدمة تجربة 1', file_no: 'T-101', at: at(T, '09:15') }, { service: 'خدمة تجربة 2', file_no: null, at: at(T, '10:05') }] },
  { day: Y, services: 0, items: [], moves: [], missing: [] }] };
(async () => {
  const br = await chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, args: ['--no-sandbox'] });
  try {
    for (const width of [1280, 390, 360]) {
      const { page, errors, asked } = await F.open(br, { width, roles: ['nursing'], scale: SHOTS ? 2 : 1 });
      await page.evaluate(v => { const c = window.SSMPDDb.client, old = c.rpc; window.muFail = false; window.muCalls = 0; c.rpc = (n, a) => { if (n !== 'nursing_my_use') return old(n, a); window.muCalls++; if (a !== undefined) throw Error('no argument is sent'); return Promise.resolve(window.muFail ? { error: { message: 'failed' } } : { data: v }); }; }, DATA);
      const S = '[data-mu-screen]', txt = s => page.locator(s).first().innerText(), shot = async n => { if (SHOTS && width !== 360) await page.screenshot({ path: path.join(SHOTS, n + '-' + width + '.png'), fullPage: true }); };
      const fine = async what => { await page.waitForTimeout(150); assert.deepEqual(await page.evaluate(s => { const r = document.querySelector(s), bad = []; if (document.scrollingElement.scrollWidth > innerWidth + 1) bad.push('sideways'); r.querySelectorAll('button').forEach(b => { const z = b.getBoundingClientRect(); if (z.height < 44 || z.width < 44) bad.push('small ' + b.textContent); }); if (/ج\.م|سعر|تكلفة|undefined|null|NaN|[٠-٩]/.test(r.innerText)) bad.push('words'); return bad; }, S), [], what + ' ' + width); };
      const FILE = '/assets/js/patients/nursing-my-use.js'; assert(!asked.includes(FILE)); assert.equal(await page.locator('[data-nh-stores]').count(), 0, 'a plain nurse');
      await page.click('[data-nd="myuse"]'); await page.waitForSelector(S + ' .calm-hero'); assert(asked.includes(FILE));
      assert.match(await txt('.calm-hero'), /أصناف سجّلتها اليوم\s*2\s*2 من 5/); assert.match(await txt('[data-box="items"]'), /جوانتي تجربة[\s\S]*6 قطعة[\s\S]*هالك 1[\s\S]*2\.5 علبة/); assert.match(await txt('[data-box="moves"]'), /هالك[\s\S]*11:10 ص · مخزن التمريض[\s\S]*10:40 ص/); assert.match(await txt('[data-box="missing"]'), /خدمة تجربة 1[\s\S]*ملف T-101[\s\S]*خدمة تجربة 2/);
      await fine('today'); await shot('nursing-my-use-today');
      await page.click('[data-mu="day"][data-v="1"]'); assert.match(await txt('[data-empty]'), /لا يوجد استهلاك مسجل باسمك أمس/); await fine('yesterday'); await shot('nursing-my-use-yesterday');
      await page.evaluate(() => { window.muFail = true; }); await page.click('[data-mu="load"]'); await page.waitForSelector('.calm-note.no'); await fine('error'); await page.evaluate(() => { window.muFail = false; }); await page.click('.calm-note [data-mu="load"]'); await page.waitForSelector('.calm-hero');
      for (const n of [0, 1]) { await page.locator('.calm-top [data-mu="back"]').nth(n).click(); await page.waitForSelector('[data-nh]'); await page.click('[data-nd="myuse"]'); await page.waitForSelector(S + ' .calm-hero'); }
      assert.deepEqual(errors, []); await page.close();
    }
    console.log('PASS «استهلاكي اليوم وأمس» 1280/390/360: today and yesterday, what is not recorded yet, empty, error, both ways out, no price');
  } finally { await br.close(); }
})().catch(e => { console.error(e); process.exit(1); });
