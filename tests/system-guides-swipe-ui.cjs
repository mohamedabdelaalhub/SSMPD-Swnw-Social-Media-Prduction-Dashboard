// ci:fast
// «دليل النظام» reader — one big page + swipe (owner 2026-12-08: «عايز في استعراض الدليل يبقي صفحة كبيرة واسحب الصفحات يمين وشمال
// بال swipe للتنقل بين الصفحات»). Real render-guides.js + mocked server (tests/helpers/system-guides-harness.cjs).
// Phones (390): REAL touch input through CDP Input.dispatchTouchEvent — RTL book direction: finger to the RIGHT = next page, to the LEFT =
// previous; a vertical drag and a two-finger move do not turn the page; the neighbouring pages are fetched before the finger gets there;
// the page fills the screen; ✕ / Esc close. Computers (1280): big page, ← (ArrowLeft) = next, → (ArrowRight) = previous, buttons, the
// table of contents can be hidden and shown again, «قريته ✓» still calls mark_guide_read. Roles: reception + super_admin.
// SHOTS=1 writes docs/ui-references/mockups/system-guides-swipe-*.png.
const assert = require('node:assert/strict'), { chromium } = require('playwright'), { openGuides, GUIDES } = require('./helpers/system-guides-harness.cjs');
const SHOTS = !!process.env.SHOTS, DIR = 'docs/ui-references/mockups/';
const BOOK = GUIDES[0];
const ct = page => page.locator('.sg-ct').textContent();
const waitCt = (page, txt) => page.waitForFunction(t => (document.querySelector('.sg-ct') || {}).textContent === t, txt, { timeout: 3000 });

async function touch(cdp, type, pts) {
  await cdp.send('Input.dispatchTouchEvent', { type, touchPoints: pts.map((p, i) => ({ x: p[0], y: p[1], id: i + 1, radiusX: 4, radiusY: 4, force: 1 })) });
}
async function drag(cdp, from, to, opts = {}) {
  const steps = opts.steps || 8, fingers = opts.fingers || 1, gap = 60;
  const at = k => Array.from({ length: fingers }, (_, f) => [from[0] + (to[0] - from[0]) * k / steps, from[1] + (to[1] - from[1]) * k / steps + f * gap]);
  await touch(cdp, 'touchStart', at(0));
  for (let k = 1; k <= steps; k++) { await touch(cdp, 'touchMove', at(k)); if (opts.onStep) await opts.onStep(k, steps); }
  if (opts.holdOpen) return;
  await touch(cdp, 'touchEnd', []);
}

(async () => {
  const browser = await chromium.launch(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}); const done = [];
  try {
    for (const role of ['reception', 'super_admin']) {
      // ── phone ──
      {
        const tag = role + '@390', { page, errors } = await openGuides(browser, 390, 844, role, { dpr: SHOTS ? 2 : 1 });
        const imgs = []; page.on('request', r => { const m = r.url().match(/\/img\/[0-9a-f-]+\/v\d+\/p-(\d+)\.webp$/); if (m) imgs.push(+m[1]); });
        const cdp = await page.context().newCDPSession(page);
        await cdp.send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
        await page.waitForSelector('.sg-g');
        await page.click('.sg-open[data-sg-open="' + BOOK.id + '"]');
        await page.waitForSelector('.sg-slide.cur .sg-sheet-page img'); await page.waitForTimeout(150);
        assert.equal(await ct(page), '1 / ' + BOOK.pages, 'opens on page 1 ' + tag);
        // one big page: the reader covers the screen and the page is the screen's width
        assert.equal(await page.locator('.sg.sg-reading').count(), 1, 'full-screen reader on phones ' + tag);
        const box = await page.locator('.sg-slide.cur .sg-sheet-page').boundingBox();
        assert(box.width >= 370, 'page fills the width (' + box.width + ') ' + tag);
        assert.match(await page.locator('.sg-rh small').textContent(), /صفحة\s*1\s*من\s*28/, '«صفحة 1 من 28» ' + tag);
        assert.equal(await page.locator('.sg-rh [data-sg-close]').isVisible(), true, '✕ visible ' + tag);
        assert.equal(await page.locator('.sg-nav [data-sg-toc]').isVisible(), true, '«الفهرس» in the bottom bar ' + tag);
        assert.equal(await page.locator('.sg-stage').evaluate(x => getComputedStyle(x).touchAction), 'pan-y pinch-zoom', 'pinch-zoom stays on ' + tag);
        // neighbours are fetched before the swipe: n+1 and n+2
        await page.waitForTimeout(150); assert(imgs.includes(2) && imgs.includes(3), 'preloads pages 2 and 3 (' + imgs.join(',') + ') ' + tag);
        // finger to the RIGHT → next page (Arabic book); the frame mid-swipe shows the next page coming from the left
        await drag(cdp, [80, 420], [310, 424], { onStep: async (k, n) => { if (k === n / 2) { const tx = await page.locator('.sg-track').evaluate(t => t.style.transform); assert.match(tx, /translateX\(\d/, 'track follows the finger ' + tag); if (SHOTS && role === 'reception') await page.screenshot({ path: DIR + 'system-guides-swipe-mid-mobile.png' }); } } });
        await waitCt(page, '2 / ' + BOOK.pages); done.push(tag + ' right→2');
        await page.waitForTimeout(120); assert(imgs.includes(4), 'after moving on, page 4 is preloaded ' + tag);
        // finger to the LEFT → back
        await drag(cdp, [310, 420], [80, 418]); await waitCt(page, '1 / ' + BOOK.pages);
        // at the first page a left swipe does nothing
        await drag(cdp, [310, 420], [60, 420]); await page.waitForTimeout(450); assert.equal(await ct(page), '1 / ' + BOOK.pages, 'no page before 1 ' + tag);
        // a vertical drag scrolls, never turns the page
        await drag(cdp, [200, 300], [214, 640]); await page.waitForTimeout(450); assert.equal(await ct(page), '1 / ' + BOOK.pages, 'vertical drag keeps the page ' + tag);
        // two fingers (pinch / pan) never turn the page
        await drag(cdp, [60, 300], [320, 300], { fingers: 2 }); await page.waitForTimeout(450); assert.equal(await ct(page), '1 / ' + BOOK.pages, 'two-finger move keeps the page ' + tag);
        // a short slow drag snaps back
        await drag(cdp, [150, 420], [185, 420], { steps: 6 }); await page.waitForTimeout(450); assert.equal(await ct(page), '1 / ' + BOOK.pages, 'short drag snaps back ' + tag);
        assert.equal(await page.locator('.sg-track').evaluate(t => t.style.transform), 'translateX(0px)', 'track back at rest ' + tag);
        // ← / → buttons still work on phones
        await page.click('[data-sg-next]'); assert.equal(await ct(page), '2 / ' + BOOK.pages, 'next button ' + tag);
        await page.click('[data-sg-prev]'); assert.equal(await ct(page), '1 / ' + BOOK.pages, 'prev button ' + tag);
        if (SHOTS && role === 'reception') { await page.waitForTimeout(300); await page.screenshot({ path: DIR + 'system-guides-swipe-page-mobile.png' }); }
        // TOC sheet (kept, ✕) → jump to the last page → «قريته ✓» in the bottom area → mark_guide_read
        await page.click('[data-sg-toc]'); await page.waitForSelector('.sg-bsheet');
        await page.click('.sg-bsheet [data-sg-go="' + BOOK.pages + '"]'); assert.equal(await ct(page), BOOK.pages + ' / ' + BOOK.pages, 'TOC jump ' + tag);
        await page.click('[data-sg-mark]'); await page.waitForFunction(() => !document.querySelector('[data-sg-mark]'));
        assert.deepEqual(await page.evaluate(() => window.calls.filter(c => c.rpc === 'mark_guide_read').pop().args), { p_guide: BOOK.id, p_version: BOOK.version }, 'mark read ' + tag);
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no sideways scroll ' + tag);
        // ✕ closes and gives the screen back
        await page.click('.sg-rh [data-sg-close]'); await page.waitForSelector('.sg-g');
        assert.equal(await page.locator('.sg.sg-reading').count(), 0, 'reader closed ' + tag);
        // Esc closes too
        await page.click('.sg-open[data-sg-open="' + BOOK.id + '"]'); await page.waitForSelector('.sg-slide.cur'); await page.keyboard.press('Escape'); await page.waitForSelector('.sg-g');
        assert.deepEqual(errors, [], 'no errors ' + tag); await page.close(); done.push(tag);
      }
      // ── computer ──
      {
        const tag = role + '@1280', { page, errors } = await openGuides(browser, 1280, 900, role, { dpr: SHOTS ? 2 : 1 });
        await page.waitForSelector('.sg-g'); await page.click('.sg-open[data-sg-open="' + BOOK.id + '"]'); await page.waitForSelector('.sg-slide.cur .sg-sheet-page img');
        assert.equal(await page.locator('.sg.sg-reading').count(), 1);
        assert.equal(await page.locator('.sg').evaluate(x => getComputedStyle(x).position), 'static', 'not a full-screen overlay on computers ' + tag);
        const w1 = (await page.locator('.sg-slide.cur .sg-sheet-page').boundingBox()).width; assert(w1 >= 560, 'big page (' + w1 + ') ' + tag);
        // keyboard: ← next, → previous (book direction)
        await page.keyboard.press('ArrowLeft'); assert.equal(await ct(page), '2 / ' + BOOK.pages, 'ArrowLeft = next ' + tag);
        await page.keyboard.press('ArrowLeft'); assert.equal(await ct(page), '3 / ' + BOOK.pages);
        await page.keyboard.press('ArrowRight'); assert.equal(await ct(page), '2 / ' + BOOK.pages, 'ArrowRight = previous ' + tag);
        await page.click('[data-sg-next]'); assert.equal(await ct(page), '3 / ' + BOOK.pages, 'next button ' + tag);
        await page.click('[data-sg-prev]'); assert.equal(await ct(page), '2 / ' + BOOK.pages, 'prev button ' + tag);
        assert.match(await page.locator('.sg-rh small').textContent(), /صفحة\s*2\s*من\s*28/);
        // TOC column kept; can be hidden for a bigger page and shown again
        assert.equal(await page.locator('.sg-toc').isVisible(), true, 'TOC column ' + tag);
        if (SHOTS && role === 'reception') { await page.waitForTimeout(300); await page.screenshot({ path: DIR + 'system-guides-swipe-reader-desktop.png', fullPage: true }); }
        await page.click('[data-sg-tocside]'); assert.equal(await page.locator('.sg-toc').isVisible(), false, 'TOC hidden ' + tag);
        const w2 = (await page.locator('.sg-slide.cur .sg-sheet-page').boundingBox()).width; assert(w2 >= w1, 'page grows without the TOC ' + tag);
        await page.click('[data-sg-tocside]'); assert.equal(await page.locator('.sg-toc').isVisible(), true, 'TOC back ' + tag);
        await page.click('.sg-toc [data-sg-go="' + BOOK.pages + '"]'); await page.click('[data-sg-mark]'); await page.waitForFunction(() => !document.querySelector('[data-sg-mark]'));
        assert((await page.evaluate(() => window.calls)).some(c => c.rpc === 'mark_guide_read'), 'mark read ' + tag);
        await page.click('[data-sg-pdf]'); await page.waitForTimeout(50);
        assert((await page.evaluate(() => window.calls)).some(c => c.signOne && c.download), '«تنزيل PDF» ' + tag);
        await page.keyboard.press('Escape'); await page.waitForSelector('.sg-g');
        assert.deepEqual(errors, [], 'no errors ' + tag); await page.close(); done.push(tag);
      }
    }
    console.log('PASS system guides swipe reader (' + done.join(', ') + '): one big page (full screen on phones), real touch swipe — finger right = next, left = previous (RTL book), vertical drag / two fingers / short drag do not turn the page, neighbours preloaded, ← / → buttons + ArrowLeft = next / ArrowRight = previous, TOC kept (sheet on phones, hide/show on computers), «قريته ✓» → mark_guide_read, «تنزيل PDF», ✕ / Esc.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exitCode = 1; });
