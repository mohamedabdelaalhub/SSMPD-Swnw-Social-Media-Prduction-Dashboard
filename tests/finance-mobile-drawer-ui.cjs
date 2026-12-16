// «الحسابات» on phones (owner 2026-12-08 «وليه الشاشة بتبوظ كدة» — 390px, super_admin, «الصرف والمستحقات» ← «طلبات صرف من الدرج»):
// the employee-debt tables (7 columns + «تأجيل / تغيير الأقساط») were wider than the screen, so the whole page slid sideways and the
// side menu looked like it pushed the content. Checked with the real header + every stylesheet + the finance scripts of index.html
// (tests/helpers/finance-mobile-harness.cjs, fake server, no database), roles super_admin and financial_manager, at 360 / 390 / 1280:
//  - every screen of «الصرف والمستحقات»: nothing wider than the screen (scrollWidth and every element's edges), no clipped text;
//  - phones: the menu is a drawer OVER the content (content box unchanged while open, scrim on top), closes on an item, on ✕ and on the scrim;
//  - phones: the tables of these screens are one card per row (label: value, accounting-shell.js data-th), the row's buttons inside the
//    card; desktop 1280 keeps real tables with their header;
//  - the buttons inside the cards still work (the «تأجيل / تغيير الأقساط» window opens and its ✕ closes it).
// Covers assets/js/finance/accounting-shell.js (data-th on every «الصرف والمستحقات» table) + assets/css/accounting-shell.css.
// SHOTS=<dir> writes the owner screenshots (390, scale 2).
const assert = require('node:assert/strict'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs');
const H = require('./helpers/finance-mobile-harness.cjs');
const SECTIONS = ['requests', 'drawer-requests', 'month-end', 'expenses-claims', 'doctor-accounts', 'doctors', 'suppliers', 'payroll', 'staff-insurance', 'staff-tax', 'staff-settlement'];
const SHOTS = process.env.SHOTS || '';
async function layout(page) {
  return page.evaluate(() => {
    const vw = innerWidth, out = [], clip = [];
    document.querySelectorAll('body *').forEach(e => {
      if (e.closest('.acs-rail,.acs-scrim')) return; // the closed drawer waits off-screen by design (fixed, outside the page flow)
      const s = getComputedStyle(e); if (s.display === 'none' || s.visibility === 'hidden') return;
      const b = e.getBoundingClientRect(); if (!b.width || !b.height) return;
      if (b.right > vw + 0.5 || b.left < -0.5) out.push(e.tagName + '.' + String(e.className && e.className.baseVal != null ? 'svg' : e.className).slice(0, 30) + ' «' + (e.textContent || '').trim().slice(0, 24) + '» ' + Math.round(b.left) + '→' + Math.round(b.right));
      if ([...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim()) && s.overflowX !== 'visible' && e.scrollWidth > e.clientWidth + 1 && e.tagName !== 'SELECT') clip.push(e.tagName + '.' + String(e.className).slice(0, 30) + ' «' + e.textContent.trim().slice(0, 24) + '»');
    });
    return { sw: document.scrollingElement.scrollWidth, vw, out: out.slice(0, 8), clip: clip.slice(0, 8) };
  });
}
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  let checked = 0;
  try {
    for (const role of ['super_admin', 'financial_manager']) for (const width of [360, 390, 1280]) {
      const mobile = width <= 860, { page, errors } = await H.open(browser, { width, role, scale: SHOTS && width === 390 ? 2 : 1 });
      for (const id of SECTIONS) {
        const where = role + ' ' + width + ' ' + id;
        if (!(await page.locator('[data-acs-go="' + id + '"]').count())) continue;
        if (mobile) {
          // the drawer opens OVER the page: the content box does not move or shrink
          const before = await page.$eval('.acs-main', m => { const r = m.getBoundingClientRect(); return [r.left, r.width]; });
          await page.click('[data-acs-open]'); await page.waitForTimeout(450);
          const st = await page.evaluate(() => { const m = document.querySelector('.acs-main').getBoundingClientRect(), r = document.querySelector('.acs-rail').getBoundingClientRect(), s = document.querySelector('.acs-scrim');
            return { main: [m.left, m.width], rail: [r.left, r.right, getComputedStyle(document.querySelector('.acs-rail')).position], z: [+getComputedStyle(document.querySelector('.acs-rail')).zIndex, +getComputedStyle(s).zIndex], scrim: getComputedStyle(s).opacity, open: document.body.classList.contains('acs-drawer-open'), sw: document.scrollingElement.scrollWidth }; });
          assert.ok(st.open, where + ': drawer opens');
          assert.deepEqual(st.main, before, where + ': the drawer does not push or narrow the content');
          assert.equal(st.rail[2], 'fixed', where + ': drawer floats over the page');
          assert.ok(st.rail[0] >= -0.5 && st.rail[1] <= width + 0.5, where + ': drawer fully on screen ' + st.rail);
          assert.ok(st.z[0] > 1000 && st.z[1] > 1000 && st.scrim === '1', where + ': scrim over the content, drawer over the scrim');
          assert.ok(st.sw <= width, where + ': no sideways scroll while the drawer is open');
          if (SHOTS && width === 390 && role === 'super_admin' && id === 'drawer-requests') await page.screenshot({ path: path.join(SHOTS, 'after-menu-open.png') });
        }
        await page.click('[data-acs-go="' + id + '"]');
        await page.waitForTimeout(650);
        if (mobile) assert.ok(!(await page.evaluate(() => document.body.classList.contains('acs-drawer-open'))), where + ': choosing an item closes the drawer');
        await page.evaluate(() => window.scrollTo(0, 0));
        const L = await layout(page);
        assert.ok(L.sw <= L.vw, where + ': no sideways scroll (' + L.sw + ' > ' + L.vw + ') ' + L.out.join(' | '));
        assert.deepEqual(L.out, [], where + ': nothing outside the screen');
        assert.deepEqual(L.clip, [], where + ': no clipped text');
        // tables: cards on phones, real tables on desktop
        const T = await page.evaluate(() => [...document.querySelectorAll('#acc-sub-view table')].filter(t => t.querySelector('thead th') && t.querySelector('tbody tr')).map(t => ({ cards: t.hasAttribute('data-acs-cards'), thead: getComputedStyle(t.querySelector('thead')).display, tr: getComputedStyle(t.querySelector('tbody tr')).display, labels: [...t.querySelectorAll('tbody tr:first-child td[data-th]')].map(td => getComputedStyle(td, '::before').content) })));
        for (const t of T) {
          assert.ok(t.cards, where + ': every table is labelled for the card view');
          if (mobile) { assert.equal(t.thead, 'none', where + ': phone: no table header'); assert.equal(t.tr, 'grid', where + ': phone: one card per row'); assert.ok(t.labels.length && t.labels.every(c => c && c !== 'none' && c !== 'normal'), where + ': phone: every cell shows its column title'); }
          else { assert.notEqual(t.thead, 'none', where + ': desktop keeps the header'); assert.equal(t.tr, 'table-row', where + ': desktop keeps table rows'); }
        }
        if (id === 'drawer-requests') {
          assert.equal(T.length, 4, where + ': the 4 employee-debt tables are there');
          // the row buttons sit inside their card, full width, and still work
          const bt = await page.evaluate(() => { const b = document.querySelector('[data-emd-resched]'), c = b.closest('tr').getBoundingClientRect(), r = b.getBoundingClientRect(); return { inside: r.left >= c.left - 0.5 && r.right <= c.right + 0.5, wide: r.width / c.width }; });
          assert.ok(bt.inside, where + ': «تأجيل / تغيير الأقساط» inside its card');
          if (mobile) assert.ok(bt.wide > 0.8, where + ': the card button is full width (' + bt.wide.toFixed(2) + ')');
          const ok = await page.evaluate(() => { const b = document.querySelector('[data-emd-ok]'), c = b.closest('tr').getBoundingClientRect(), r = b.getBoundingClientRect(); return r.left >= c.left - 0.5 && r.right <= c.right + 0.5; });
          assert.ok(ok, where + ': «موافقة» inside its card');
          const st = await page.$eval('[data-emd-items] .rdr-st.ok', e => { const r = document.createRange(); r.selectNodeContents(e); return new Set([...r.getClientRects()].map(x => Math.round(x.top))).size; });
          assert.equal(st, 1, where + ': «اتعتمد القيد» stays on one line');
          if (SHOTS && width === 390 && role === 'super_admin') {
            await page.screenshot({ path: path.join(SHOTS, 'after-menu-closed.png') });
            await page.locator('[data-emd-items]').scrollIntoViewIfNeeded(); await page.evaluate(() => window.scrollBy(0, -90));
            await page.screenshot({ path: path.join(SHOTS, 'after-employee-debt.png') });
            await page.locator('[data-emd-resched]').first().scrollIntoViewIfNeeded(); await page.evaluate(() => window.scrollBy(0, -160));
            await page.screenshot({ path: path.join(SHOTS, 'after-payroll-debts.png') });
          }
        }
        if (id === 'payroll' && SHOTS && width === 390 && role === 'super_admin') await page.screenshot({ path: path.join(SHOTS, 'after-payroll-screen.png'), fullPage: true });
        checked++;
      }
      if (mobile) {
        // ✕ and the scrim close the drawer too (rule 10)
        await page.click('[data-acs-open]'); await page.waitForTimeout(450);
        await page.click('.acs-rail [data-acs-close]'); await page.waitForTimeout(450);
        assert.ok(!(await page.evaluate(() => document.body.classList.contains('acs-drawer-open'))), role + ' ' + width + ': ✕ closes the drawer');
        await page.click('[data-acs-open]'); await page.waitForTimeout(450);
        await page.mouse.click(12, 400); await page.waitForTimeout(450);
        assert.ok(!(await page.evaluate(() => document.body.classList.contains('acs-drawer-open'))), role + ' ' + width + ': tapping the scrim closes the drawer');
      }
      // the «تأجيل / تغيير الأقساط» window opens from the card and its ✕ closes it
      await H.go(page, 'drawer-requests');
      await page.evaluate(() => { const c = window.SSMPDDb.client, o = c.rpc; c.rpc = async (n, a) => n === 'clinic_finance_employee_debt_change' && a.p_action === 'schedule' ? { data: { this_month: '2026-12-01', debts: [{ id: 'd1', person_name: 'أحمد سمير الشربيني', amount: 12500, schedule: [{ month: '2027-01-01', amount: 2083.33 }, { month: '2027-02-01', amount: 2083.33 }] }] } } : o(n, a); });
      await page.locator('[data-emd-resched]').first().click();
      await page.waitForSelector('.emd-modal [data-emd-x]');
      await page.click('.emd-modal [data-emd-x]');
      assert.equal(await page.locator('.emd-modal').count(), 0, role + ' ' + width + ': ✕ closes the reschedule window');
      assert.deepEqual(errors, [], role + ' ' + width + ': no page errors');
      await page.close();
    }
    // ---- owner 2026-12-08 «تكملة الخرا.»: a fresh load on a real phone (isMobile: an over-wide page widens the layout viewport) ----
    for (const width of [360, 390]) {
      const { page, errors } = await H.open(browser, { width, role: 'super_admin', mobile: true, scale: SHOTS && width === 390 ? 2 : 1, height: 800,
        before: () => { try { localStorage.setItem('ssmpd_acs_closed_me', JSON.stringify(['home', 'cash', 'review', 'accounting', 'reports', 'pricing', 'inventory', 'settings'])); } catch (_) {} } });
      const where = 'fresh ' + width;
      const fresh = async (tag) => page.evaluate(() => { const r = document.querySelector('.acs-rail'), m = document.querySelector('.acs-main').getBoundingClientRect(), rs = getComputedStyle(r);
        return { open: document.body.classList.contains('acs-drawer-open'), vis: rs.visibility, scrim: getComputedStyle(document.querySelector('.acs-scrim')).visibility, iw: innerWidth, sw: document.scrollingElement.scrollWidth, main: [m.left, m.right] }; });
      let f = await fresh();
      assert.ok(!f.open && f.vis === 'hidden' && f.scrim === 'hidden', where + ': no drawer/rail on load (desktop-collapsed groups remembered) ' + JSON.stringify(f));
      assert.equal(f.iw, width, where + ': the page is not wider than the phone');
      assert.ok(f.main[0] <= 20 && f.main[1] >= width - 20, where + ': content takes the full width ' + f.main);
      // even if some block inside a section is too wide, the page does not widen and the closed drawer never shows
      await page.evaluate(() => { const x = document.createElement('div'); x.id = 'too-wide'; x.style.width = '900px'; x.style.height = '4px'; document.querySelector('#acc-sub-view').prepend(x); });
      f = await fresh();
      assert.ok(f.iw === width && f.sw <= width && f.vis === 'hidden', where + ': a too-wide block stays inside the content ' + JSON.stringify(f));
      await page.evaluate(() => document.getElementById('too-wide').remove());
      // section name in the bar: on its own line (no «…الحساباتطلبات») on these widths
      await H.go(page, 'drawer-requests');
      const bar = await page.evaluate(() => { const s = document.querySelector('.acs-open span').getBoundingClientRect(), b = document.querySelector('.acs-open b').getBoundingClientRect(); return { below: b.top >= s.bottom - 2, b: document.querySelector('.acs-open b').textContent }; });
      assert.ok(bar.below && bar.b === 'طلبات صرف من الدرج', where + ': section name on its own line under «أقسام الحسابات»');
      assert.match(await page.textContent('.fst-path'), /الحسابات › الصرف والمستحقات/, where + ': page path keeps its ›');
      if (SHOTS && width === 390) { await page.evaluate(() => scrollTo(0, 0)); await page.screenshot({ path: path.join(SHOTS, 'after2-fresh-load.png') }); }
      // the drawer opens over the page with readable names and a scrim
      await page.click('[data-acs-open]'); await page.waitForTimeout(450);
      const o = await page.evaluate(() => { const r = document.querySelector('.acs-rail').getBoundingClientRect(); const labels = [...document.querySelectorAll('.acs-rail .acs-l')].filter(l => l.offsetParent && l.getBoundingClientRect().height);
        return { vis: getComputedStyle(document.querySelector('.acs-rail')).visibility, scrim: [getComputedStyle(document.querySelector('.acs-scrim')).visibility, getComputedStyle(document.querySelector('.acs-scrim')).opacity], rail: [r.left, r.right, r.width],
          n: labels.length, cut: labels.filter(l => l.scrollWidth > l.clientWidth + 1 || l.getBoundingClientRect().left < r.left || l.getBoundingClientRect().right > r.right).map(l => l.textContent), named: labels.some(l => l.textContent === 'طلبات صرف من الدرج') }; });
      assert.ok(o.vis === 'visible' && o.scrim[0] === 'visible' && o.scrim[1] === '1', where + ': drawer + scrim visible when opened');
      assert.ok(o.rail[0] >= 0 && o.rail[1] <= width + 0.5 && o.rail[2] >= 250, where + ': drawer wide and fully on screen ' + o.rail);
      assert.ok(o.n > 10 && o.named && !o.cut.length, where + ': section names readable in the drawer ' + o.cut.join('،'));
      if (SHOTS && width === 390) await page.screenshot({ path: path.join(SHOTS, 'after2-drawer-open.png') });
      await page.click('[data-acs-go="payroll"]'); await page.waitForTimeout(500);
      assert.equal(await page.evaluate(() => document.body.classList.contains('acs-drawer-open') + '|' + getComputedStyle(document.querySelector('.acs-rail')).visibility), 'false|hidden', where + ': drawer closes after choosing');
      // a booking card («حجز جديد من ماسا», app-toasts.js) never covers the header
      await page.addScriptTag({ path: path.join(H.ROOT, 'assets/js/app-toasts.js') });
      await page.evaluate(() => { const S = window.SSMPDAppToasts.state; S.me = { id: 'me' }; S.bookings = [{ id: 'b1', patient_name: 'منار موسى', provider_name: 'د. دينا', department: 'تغذية', source_label: 'ماسا', created_at: new Date().toISOString() }]; S.decisions = []; window.SSMPDAppToasts.paint(); window.scrollTo(0, 0); });
      const t = await page.evaluate(() => { const a = document.querySelector('#app-toasts .atx').getBoundingClientRect(), h = document.querySelector('.topbar').getBoundingClientRect(); return { a: [a.top, a.bottom, a.left, a.right], h: [h.top, h.bottom], ih: innerHeight }; });
      assert.ok(t.a[0] >= t.h[1] && t.a[1] <= t.ih && t.a[2] >= 0 && t.a[3] <= width, where + ': booking card below the header and on screen ' + JSON.stringify(t));
      if (SHOTS && width === 390) { await page.waitForTimeout(400); await page.screenshot({ path: path.join(SHOTS, 'after2-booking-toast.png') }); }
      assert.deepEqual(errors, [], where + ': no page errors');
      await page.close();
    }
    // between 441 and 860 the bar keeps one line with a › between «أقسام الحسابات» and the section
    { const { page } = await H.open(browser, { width: 700, role: 'financial_manager', mobile: true, section: 'drawer-requests' });
      const sep = await page.evaluate(() => getComputedStyle(document.querySelector('.acs-open b'), '::before').content);
      assert.equal(sep, '"›"', '700: › between «أقسام الحسابات» and the section'); await page.close(); }
    assert.ok(checked >= 60, 'checked ' + checked + ' screens');
    console.log('PASS finance on phones (' + checked + ' screen checks, super_admin + financial_manager, 360/390/1280): «الصرف والمستحقات» never wider than the screen, no clipped text; drawer over the content (closes on item / ✕ / scrim); fresh phone load with remembered desktop groups: no rail strip, full-width content, readable drawer + scrim, too-wide block contained, bar name on its own line / ›, booking card under the header; tables → cards ≤860 and tables at 1280; card buttons work');
  } catch (e) { console.error(e); process.exitCode = 1; } finally { await browser.close(); }
})();
