// ci:fast
// «دليل النظام» — reading is recorded by itself (owner 2026-12-08: «شيل الجملة بتاعت قريته دي خالص، لما يخلص يظهر فقط تم الاطلاع
// علي الدليل»). Real render-guides.js + mocked server (tests/helpers/system-guides-harness.cjs).
// - Reaching the LAST page (real touch swipes at 390, keyboard at 1280) calls mark_guide_read(guide, version) exactly once — no button —
//   then only «تم الاطلاع على الدليل ✓». Going back and forth / reopening never calls it again; a guide already seen shows the line.
// - No hint box, no «قريته» anywhere (reader, cards, filters, «مين اطّلع على إيه»); «لسه» → «لم يطّلع بعد».
// - A failed call shows the quiet «ماتسجّلش — حاول تاني» link, which records it.
// Roles: reception (phone + computer), super_admin (failure + matrix), general_manager (matrix wording).
// SHOTS=1 writes docs/ui-references/mockups/system-guides-autoread-*.png.
const assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs'), { openGuides, GUIDES } = require('./helpers/system-guides-harness.cjs');
const SHOTS = !!process.env.SHOTS, DIR = 'docs/ui-references/mockups/';
const BOOK = GUIDES[0], ASSIST = GUIDES[1], SHIFT = GUIDES[2];
const ct = page => page.locator('.sg-ct').textContent();
const waitCt = (page, t) => page.waitForFunction(x => (document.querySelector('.sg-ct') || {}).textContent === x, t, { timeout: 3000 });
const marks = page => page.evaluate(() => window.calls.filter(c => c.rpc === 'mark_guide_read'));
const OLD = /قريته|قريت|لسه ماقريتهاش|مين قرا|اسحب الصفحة يمين للي بعدها|في آخر صفحة هيظهر/;
async function noOldWords(page, tag) { const t = await page.locator('.sg').innerText(); assert(!OLD.test(t), 'no «قريته» / hint text ' + tag + ': ' + (t.match(OLD) || [])[0]); }
async function touch(cdp, type, pts) { await cdp.send('Input.dispatchTouchEvent', { type, touchPoints: pts.map((p, i) => ({ x: p[0], y: p[1], id: i + 1 })) }); }
async function swipe(cdp, x0, x1, y = 420) { await touch(cdp, 'touchStart', [[x0, y]]); for (let k = 1; k <= 8; k++) await touch(cdp, 'touchMove', [[x0 + (x1 - x0) * k / 8, y + 2]]); await touch(cdp, 'touchEnd', []); }

(async () => {
  const browser = await chromium.launch(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}); const done = [];
  try {
    // ── reception, phone: real touch swipes to the end ──
    {
      const tag = 'reception@390', { page, errors } = await openGuides(browser, 390, 844, 'reception', { dpr: SHOTS ? 2 : 1 });
      const cdp = await page.context().newCDPSession(page); await cdp.send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
      await page.waitForSelector('.sg-g');
      assert.equal(await page.locator('[data-sg-filter="unread"]').innerText().then(t => t.replace(/\s+/g, ' ').trim()), 'لم يطّلع بعد ' + 4, 'filter pill wording ' + tag);
      assert.equal(await page.locator('.sg-read').filter({ hasText: 'لم يطّلع بعد' }).count(), 4, 'cards say «لم يطّلع بعد» ' + tag);
      await noOldWords(page, tag + ' cards');
      await page.click('.sg-open[data-sg-open="' + BOOK.id + '"]'); await page.waitForSelector('.sg-slide.cur img');
      assert.equal(await page.locator('.sg-seen').count(), 0, 'no badge on page 1 ' + tag); await noOldWords(page, tag + ' page 1');
      await page.click('[data-sg-toc]'); await page.click('.sg-bsheet [data-sg-go="' + (BOOK.pages - 2) + '"]'); await waitCt(page, (BOOK.pages - 2) + ' / ' + BOOK.pages);
      assert.equal((await marks(page)).length, 0, 'nothing recorded before the end ' + tag);
      await swipe(cdp, 80, 320); await waitCt(page, (BOOK.pages - 1) + ' / ' + BOOK.pages);
      assert.equal((await marks(page)).length, 0, 'page 27 is not the end ' + tag);
      await swipe(cdp, 80, 320); await waitCt(page, BOOK.pages + ' / ' + BOOK.pages);
      await page.waitForSelector('.sg-seen:not(.sg-fail)');
      assert.equal(await page.locator('.sg-seen').innerText(), 'تم الاطلاع على الدليل ✓', 'badge ' + tag);
      let m = await marks(page); assert.equal(m.length, 1, 'recorded once ' + tag); assert.deepEqual(m[0].args, { p_guide: BOOK.id, p_version: BOOK.version });
      assert.equal(await page.locator('[data-sg-mark], [data-sg-retry]').count(), 0, 'no button ' + tag); await noOldWords(page, tag + ' last page');
      if (SHOTS) { await page.waitForTimeout(300); await page.screenshot({ path: DIR + 'system-guides-autoread-last-mobile.png' }); }
      // back and forth on the last page: no second call
      await swipe(cdp, 320, 80); await waitCt(page, (BOOK.pages - 1) + ' / ' + BOOK.pages);
      assert.equal(await page.locator('.sg-seen').count(), 1, 'badge stays on other pages once seen ' + tag);
      await swipe(cdp, 80, 320); await waitCt(page, BOOK.pages + ' / ' + BOOK.pages); await page.waitForTimeout(200);
      assert.equal((await marks(page)).length, 1, 'no duplicate call on revisit ' + tag);
      // close → card says «تم الاطلاع ✓»; reopen → badge on page 1, no new call
      await page.click('.sg-rh [data-sg-close]'); await page.waitForSelector('.sg-g');
      assert.equal(await page.locator('.sg-read.sg-pos').innerText(), 'تم الاطلاع ✓', 'card pill ' + tag);
      assert.equal(await page.locator('[data-sg-filter="unread"] em').innerText(), '3', 'unread count drops ' + tag);
      await noOldWords(page, tag + ' cards after');
      if (SHOTS) await page.screenshot({ path: DIR + 'system-guides-autoread-cards-mobile.png', fullPage: true });
      await page.click('.sg-open[data-sg-open="' + BOOK.id + '"]'); await page.waitForSelector('.sg-seen:not(.sg-fail)');
      assert.equal(await ct(page), '1 / ' + BOOK.pages); await page.waitForTimeout(150);
      assert.equal((await marks(page)).length, 1, 'reopening a seen guide does not call again ' + tag);
      assert.deepEqual(errors, [], 'no errors ' + tag); await page.close(); done.push(tag);
    }
    // ── reception, computer: keyboard to the end ──
    {
      const tag = 'reception@1280', { page, errors } = await openGuides(browser, 1280, 900, 'reception', { dpr: SHOTS ? 2 : 1 });
      await page.waitForSelector('.sg-g');
      if (SHOTS) await page.screenshot({ path: DIR + 'system-guides-autoread-cards-desktop.png', fullPage: true });
      await page.click('.sg-open[data-sg-open="' + ASSIST.id + '"]'); await page.waitForSelector('.sg-slide.cur img');
      await page.click('.sg-toc [data-sg-go="' + (ASSIST.pages - 2) + '"]');
      await page.keyboard.press('ArrowLeft'); assert.equal(await ct(page), (ASSIST.pages - 1) + ' / ' + ASSIST.pages);
      assert.equal((await marks(page)).length, 0, 'nothing before the end ' + tag);
      await page.keyboard.press('ArrowLeft'); assert.equal(await ct(page), ASSIST.pages + ' / ' + ASSIST.pages);
      await page.waitForSelector('.sg-seen:not(.sg-fail)');
      const m = await marks(page); assert.equal(m.length, 1, 'recorded once ' + tag); assert.deepEqual(m[0].args, { p_guide: ASSIST.id, p_version: ASSIST.version });
      await noOldWords(page, tag);
      if (SHOTS) { await page.waitForTimeout(300); await page.screenshot({ path: DIR + 'system-guides-autoread-last-desktop.png', fullPage: true }); }
      await page.keyboard.press('ArrowRight'); await page.keyboard.press('ArrowLeft'); await page.waitForTimeout(150);
      assert.equal((await marks(page)).length, 1, 'no duplicate ' + tag);
      assert.deepEqual(errors, [], 'no errors ' + tag); await page.close(); done.push(tag);
    }
    // ── super_admin: a failed call → quiet retry link; then «مين اطّلع على إيه» wording ──
    for (const role of ['super_admin', 'general_manager']) {
      const tag = role + '@1280', { page, errors } = await openGuides(browser, 1280, 900, role, { dpr: SHOTS ? 2 : 1 });
      await page.waitForSelector('.sg-g');
      if (role === 'super_admin') {
        await page.evaluate(() => { const c = window.SSMPDDb.client, real = c.rpc; let fail = 1; c.rpc = (n, a) => { if (n === 'mark_guide_read' && fail-- > 0) { window.calls.push({ rpc: n, args: a, failed: true }); return Promise.resolve({ data: null, error: { message: 'network' } }); } return real(n, a); }; });
        await page.click('.sg-open[data-sg-open="' + SHIFT.id + '"]'); await page.waitForSelector('.sg-slide.cur img');
        await page.click('.sg-toc [data-sg-go="' + SHIFT.pages + '"]');
        await page.waitForSelector('[data-sg-retry]');
        assert.equal(await page.locator('[data-sg-retry]').innerText(), 'ماتسجّلش — حاول تاني', 'retry link ' + tag);
        assert.equal((await marks(page)).length, 1, 'one failed attempt, no automatic loop ' + tag);
        await page.click('[data-sg-go="1"]'); await page.click('.sg-toc [data-sg-go="' + SHIFT.pages + '"]'); await page.waitForTimeout(150);
        assert.equal((await marks(page)).length, 1, 'revisiting does not hammer the server ' + tag);
        await page.click('[data-sg-retry]'); await page.waitForSelector('.sg-seen:not(.sg-fail)');
        const m = await marks(page); assert.equal(m.length, 2, 'retry records it ' + tag); assert.deepEqual(m[1].args, { p_guide: SHIFT.id, p_version: SHIFT.version });
        await page.keyboard.press('Escape'); await page.waitForSelector('.sg-g');
      }
      assert.equal(await page.locator('[data-sg-reads]').innerText(), 'مين اطّلع على إيه', 'button wording ' + tag);
      await page.click('[data-sg-reads]'); await page.waitForSelector('.sg-mx'); await page.waitForTimeout(80);
      assert.equal(await page.locator('.sg-rh h2').innerText(), 'مين اطّلع على إيه', 'matrix title ' + tag);
      assert.match(await page.locator('.sg-rh small').innerText(), /تم الاطلاع، أو لم يطّلع بعد/);
      assert(await page.locator('.sg-mx .sg-no').count() > 0 && (await page.locator('.sg-mx .sg-no').first().innerText()) === 'لم يطّلع بعد', 'cells ' + tag);
      assert.match(await page.locator('.sg-sum').innerText(), /تم الاطلاع ✓ في الصفحة دي[\s\S]*لم يطّلع بعد/, 'summary tiles ' + tag);
      const t = await page.locator('.sg').innerText(); assert(!/قريته|مين قرا|قراءة ✓|(^|\s)لسه(\s|$)/.test(t), 'no old words in the matrix ' + tag);
      if (SHOTS && role === 'super_admin') await page.screenshot({ path: DIR + 'system-guides-autoread-matrix-desktop.png', fullPage: true });
      await page.click('[data-sg-readsx]'); await page.waitForSelector('.sg-g');
      assert.deepEqual(errors, [], 'no errors ' + tag); await page.close(); done.push(tag);
    }
    console.log('PASS system guides auto-read (' + done.join(', ') + '): last page (touch swipes at 390, keyboard at 1280) → mark_guide_read(guide, version) exactly once, «تم الاطلاع على الدليل ✓» only — no hint box, no button, no «قريته»; revisits / reopening → no second call; failure → «ماتسجّلش — حاول تاني» retries; cards «تم الاطلاع ✓» / «لم يطّلع بعد», filter «لم يطّلع بعد», «مين اطّلع على إيه» wording for super_admin + general_manager.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exitCode = 1; });
