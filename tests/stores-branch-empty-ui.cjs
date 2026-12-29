// ci:fast
// The stores screen follows the branch picked at the top (20261229600000), on the REAL dashboard (index.html with every script and stylesheet), at 390 and 1280. Fake server, sample data.
//  - a branch without stores: «لا توجد مخازن لهذا الفرع», not a loading failure and no error message; the stores of the branch before it leave the screen;
//  - back to the first branch: its stores again, and the store chosen under the other branch is not asked for;
//  - any other failure still shows the failure card.
// SHOTS=<dir> saves the pictures shown to the owner.
const path = require('path'), assert = require('node:assert/strict'); const { chromium } = require('./helpers/page-playwright.cjs'); const { openRealHome } = require('./helpers/real-home.cjs');
const SHOTS = process.env.SHOTS, SONO = '00000000-0000-4000-8000-000000000002', OTHER = 'b0000000-0000-4000-8000-000000000002';
(async () => {
  const browser = await chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, args: ['--no-sandbox'] });
  try {
    for (const width of [390, 1280]) {
      const { page, errors } = await openRealHome(browser, { width, approvals: 0, notif: '0', role: 'super_admin' });
      await page.evaluate(({ SONO, OTHER }) => {
        window.__asked = []; window.__toasts = []; let active = SONO; const old = window.__fake.rpc;
        const ctx = () => ({ can_switch: true, sees_all: true, active_branch_id: active, branches: [{ id: SONO, name_ar: 'الفرع الرئيسي - حدائق الأهرام', kind: 'branch', is_default: true }, { id: OTHER, name_ar: 'زمزم', kind: 'branch', is_default: false }] });
        const snap = { workspace_version: 2, location_id: 'n', me: 'admin-1', can_manage: true, can_setup: true, items: [{ id: 'i1', name: 'شاش طبي', base_unit: 'لفة', on_hand: 40, minimum_quantity: 5 }], lots: [], suppliers: [], requests: [], movements: [], alerts: [], imports: [], schedules: [], audit: [], counts: [], transfers: [],
          balances: [{ location_id: 'n', item_id: 'i1', quantity: 40 }], staff: [], branches: [], locations: [{ id: 'n', name: 'مخزن التمريض', kind: 'substore', can_view: true }, { id: 'p', name: 'مخزن الصيدلية', kind: 'substore', can_view: true }] };
        window.__fake.rpc = (n, a) => {
          if (n === 'branches_context') return Promise.resolve({ data: ctx(), error: null });
          if (n === 'set_active_branch') { active = a.p_branch || null; return Promise.resolve({ data: ctx(), error: null }); }
          if (n === 'inventory_workspace_snapshot') { window.__asked.push([active, a.p_location]);
            if (window.__broken) return Promise.resolve({ data: null, error: { code: '57014', message: 'canceling statement' } });
            return Promise.resolve(active === OTHER ? { data: null, error: { code: 'P0001', message: 'لم تُحدد مسؤوليات مخازن لهذا الحساب', hint: 'no_store_in_branch' } } : { data: JSON.parse(JSON.stringify(snap)), error: null }); }
          if (n === 'inventory_people') return Promise.resolve(active === OTHER ? { data: null, error: { code: 'P0001', message: 'غير مسموح بعرض موظفي المخزن' } } : { data: [], error: null });
          if (n === 'inventory_stores_overview') return Promise.resolve({ data: null, error: { code: '42883', message: 'x' } });
          return old(n, a); };
        const T = window.SSMPDToast, err = T && T.error; if (T) T.error = m => { window.__toasts.push(m); return err.call(T, m); };
        return window.SSMPDBranches.load(true).then(() => { window.SSMPDBranches.topPicker(); const go = () => document.querySelector('[data-goto="accounting"]').click(); go(); return new Promise(r => setTimeout(r, 800)).then(() => { window.SSMPDRenderAccounting.openInventory(); go(); }); });
      }, { SONO, OTHER });
      const pick = async id => { await page.click('[data-br-top]'); await page.click(`.br-menu [data-br-pick="${id}"]`); }, text = () => page.evaluate(() => document.querySelector('#view-container').innerText);
      const fits = async () => { const s = await page.evaluate(() => [document.documentElement.scrollWidth, innerWidth]); assert(s[0] <= s[1] + 1, 'wider than the screen ' + s); };
      await page.waitForFunction(() => /مخزن التمريض/.test(document.querySelector('#view-container').innerText), null, { timeout: 20000 });
      await page.evaluate(() => window.SSMPDInventoryWorkspace.select('p'));

      await pick(OTHER); await page.waitForSelector('[data-inv-no-stores]', { timeout: 20000 });
      assert.match(await page.locator('[data-inv-no-stores]').innerText(), /لا توجد مخازن لهذا الفرع/); assert.match(await text(), /اختر الفرع من أعلى الشاشة/);
      assert(!/مخزن التمريض|شاش طبي|تعذر تحميل المخزن|Supabase/.test(await text()), 'nothing of the first branch, and no failure'); await fits();
      assert.deepEqual(await page.evaluate(() => window.__toasts), [], 'no error message');
      assert.deepEqual(await page.evaluate(() => window.__asked.filter(x => x[0] !== '00000000-0000-4000-8000-000000000002').map(x => x[1])), await page.evaluate(() => window.__asked.filter(x => x[0] !== '00000000-0000-4000-8000-000000000002').map(() => null)), 'the store chosen under the first branch is not asked for');
      if (SHOTS) { await page.waitForTimeout(700); await page.screenshot({ path: path.join(SHOTS, width + '-no-stores.png') }); }

      await pick(SONO); await page.waitForFunction(() => /مخزن التمريض/.test(document.querySelector('#view-container').innerText), null, { timeout: 20000 });
      assert.equal(await page.locator('[data-inv-no-stores]').count(), 0);
      await page.evaluate(() => { window.__broken = true; window.dispatchEvent(new CustomEvent('ssmpd:branch-change', { detail: {} })); });
      await page.waitForFunction(() => /تعذر تحميل المخزن/.test(document.querySelector('#view-container').innerText), null, { timeout: 20000 });
      assert((await page.evaluate(() => window.__toasts)).length > 0, 'a real failure is still told');
      assert.deepEqual(errors, []); await page.context().close();
    }
    console.log('stores-branch-empty-ui passed');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
