// ci:fast
// Branch picker above everything (owner 2026-12-20 «شوفلي لما بفتح الفروع بيبقى شكلها كدة», docs/owner-decisions/01-look-and-use/
// 2026-12-20-branch-picker.md): on his phone the list opened BEHIND the orange approvals banner and ran past the left edge. On the REAL
// index.html (tests/helpers/real-home.cjs: super admin, 1 approval → the orange banner, 2 branches) at 390, 360 and 1440:
//  - the picker is fully inside the screen and nothing covers it: elementFromPoint at every option (and ✕) returns that option;
//  - phones: a full-width sheet at the bottom; wider screens: the dropdown under the button;
//  - title «اختر الفرع», the current branch marked (aria-current + ✓), ✕ / Esc / a tap outside close it;
//  - picking a branch still asks the server (set_active_branch) and closes it — the switching itself is unchanged.
// SHOTS=1 writes docs/ui-references/mockups/2026-12-20-branch-picker/{390,360,1440}-open.png.
const path = require('path'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs');
const { openRealHome, ROOT } = require('./helpers/real-home.cjs');
const SHOTS = !!process.env.SHOTS, OUT = path.resolve(ROOT, process.env.SHOTS_DIR || 'docs/ui-references/mockups/2026-12-20-branch-picker');

(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [390, 360, 1440]) {
      const tag = String(width), phone = width <= 768;
      const { page, ctx, errors } = await openRealHome(browser, { width, scale: SHOTS ? 2 : 1 });
      const { height: H } = page.viewportSize();
      assert.equal(await page.locator('.apb-bar').first().isVisible(), true, tag + ' the orange banner is there');
      const btn = page.locator('#br-top [data-br-top]'), menu = page.locator('.br-menu');
      const open = async () => { await btn.click(); await page.waitForTimeout(200); assert.equal(await menu.isVisible(), true, tag + ' the picker opens'); };
      await open();
      assert.equal(await btn.getAttribute('aria-expanded'), 'true');
      assert.equal((await page.locator('.br-menu-hd span').innerText()).trim(), 'اختر الفرع', tag + ' title');
      const m = await menu.boundingBox();
      assert(m.x >= 0 && m.y >= 0 && m.x + m.width <= width + 0.5 && m.y + m.height <= H + 0.5, `${tag} inside the screen ${JSON.stringify(m)}`);
      if (phone) assert(Math.abs(m.width - width) < 1 && Math.abs(m.y + m.height - H) < 1, tag + ' a full-width sheet at the bottom');
      else { const b = await btn.boundingBox(); assert(m.y >= b.y + b.height, tag + ' the dropdown sits under the button'); }
      // nothing covers it: every option and ✕ is the element at its own centre
      const covered = await page.evaluate(() => [...document.querySelectorAll('.br-menu [data-br-pick], .br-menu [data-br-menu-x]')].map(e => {
        const r = e.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2, hit = document.elementFromPoint(x, y);
        return hit && (hit === e || e.contains(hit)) ? null : (e.textContent.trim() + ' ← ' + (hit ? hit.className || hit.tagName : 'nothing')); }).filter(Boolean));
      assert.deepEqual(covered, [], tag + ' no option is covered (banner / header / floating buttons)');
      assert(await page.locator('.br-menu [data-br-pick]').count() >= 3, tag + ' «كل الفروع» + the branches');
      const cur = page.locator('.br-menu [data-br-pick][aria-current="true"]');
      assert.equal(await cur.count(), 1, tag + ' the current branch is marked');
      assert.match(await cur.innerText(), /الفرع الرئيسي/);
      assert.equal(await cur.evaluate(e => getComputedStyle(e, '::after').content), '"✓"', tag + ' ✓ on the current branch');
      const noCut = await page.evaluate(() => [...document.querySelectorAll('.br-menu [data-br-pick]')].filter(e => e.scrollWidth > e.clientWidth + 1).map(e => e.textContent));
      assert.deepEqual(noCut, [], tag + ' no option text cut');
      if (SHOTS) await page.screenshot({ path: path.join(OUT, `${width}-open.png`) });
      // ✕ / Esc / a tap outside close it
      await page.locator('.br-menu [data-br-menu-x]').click(); await page.waitForTimeout(100);
      assert.equal(await menu.count(), 0, tag + ' ✕ closes'); assert.equal(await btn.getAttribute('aria-expanded'), 'false');
      await open(); await page.keyboard.press('Escape'); await page.waitForTimeout(100);
      assert.equal(await menu.count(), 0, tag + ' Esc closes');
      await open(); await page.mouse.click(phone ? width / 2 : width - 300, phone ? 330 : 600); await page.waitForTimeout(100);
      assert.equal(await menu.count(), 0, tag + ' a tap outside closes');
      await open(); await btn.click(); await page.waitForTimeout(100);
      assert.equal(await menu.count(), 0, tag + ' the button closes it again');
      // a pick still switches through the server
      await page.evaluate(() => { const f = window.__fake, rpc = f.rpc; window.__picked = []; window.__changed = 0; window.addEventListener('ssmpd:branch-change', () => { window.__changed++; }); f.rpc = (n, a) => { if (n === 'set_active_branch') { window.__picked.push(a); return Promise.resolve({ data: { can_switch: true, active_branch_id: 2, branches: [{ id: 1, name_ar: 'الفرع الرئيسي - حدائق الأهرام' }, { id: 2, name_ar: 'زمزم' }] }, error: null }); } return rpc(n, a); }; });
      await open(); await page.locator('.br-menu [data-br-pick="2"]').click(); await page.waitForTimeout(300);
      assert.deepEqual(await page.evaluate(() => window.__picked), [{ p_branch: '2' }], tag + ' set_active_branch asked once');
      assert.equal(await page.locator('.br-menu').count(), 0, tag + ' closes after the pick');
      assert.equal(await page.evaluate(() => window.__changed), 1, tag + ' the screens are told the branch changed (ssmpd:branch-change)');
      assert.deepEqual(errors, [], tag + ' no page errors');
      await ctx.close();
    }
    console.log('PASS branch picker on the real index.html @390/360/1440: above the orange banner, fully inside the screen, no option covered (elementFromPoint), bottom sheet on phones / dropdown on desktop, «اختر الفرع», current branch marked, ✕ / Esc / outside / button close it, a pick still calls set_active_branch');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
