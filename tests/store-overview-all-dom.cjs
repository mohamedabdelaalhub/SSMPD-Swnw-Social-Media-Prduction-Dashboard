// ci:fast
// «نظرة على المخزن» opens on all the stores, on the REAL dashboard (index.html with every script and stylesheet, tests/helpers/real-home.cjs) at 390 and 1280.
// Every control is pressed: the figures, «عرض المخزن» of a store (its figures and handlers in the same look) and the back arrow, «المكان» (a store, all the stores), the windows and their → ✕ Esc,
// the search, «كل الأصناف», «كل التنبيهات», «تمت المراجعة», Excel, print, the search over the stores and the stores' settings. Then: no cost right, one store only, a server without
// the new function, a failed read. Invented stores, items and amounts. SHOTS=<dir> saves the screenshots.
const path = require('path'), assert = require('node:assert/strict'); const { chromium } = require('./helpers/page-playwright.cjs'); const { openRealHome } = require('./helpers/real-home.cjs');
const SHOTS = process.env.SHOTS;
async function open(browser, width, mode) {
  const x = await openRealHome(browser, { width, approvals: 0, notif: '0', role: 'super_admin', ...(SHOTS ? { scale: 2 } : {}) });
  if (mode === 'nofile') await x.page.route('**/inventory-overview-all.js*', r => r.abort());
  await x.page.evaluate(mode => {
    window.__calls = []; window.__mode = mode; window.print = () => { window.__printed = (window.__printed || 0) + 1; };
    const C = '00000000-0000-4000-8000-000000000001', names = { [C]: 'مخزن تجريبي 1', s2: 'مخزن تجريبي 2', s3: 'مخزن تجريبي 3', s4: 'مخزن تجريبي 4' }, F = 'فرع تجريبي';
    const I = [['أ', 'سرنجة', 10, 95, { s2: 30, s4: 10 }], ['ب', 'أمبول', 10, 22, { s3: 6 }], ['ج 500 مجم', 'فايل', 5, 60, { s3: 18 }], ['د', 'قطعة', 50, 4, { s2: 80, s3: 25, s4: 15 }], ['هـ', 'علبة', 4, 130, { s2: 2 }], ['و', 'قطعة', 20, 8.5, { s2: 40, s4: 35 }]]
      .map((r, k) => ({ id: 'i' + k, sku: 'T-' + k, name: 'صنف تجريبي ' + r[0], base_unit: r[1], minimum_quantity: r[2], current_sale_price: r[3], at: r[4], units_per_pack: 1, category: 'عام' }));
    for (let k = 6; k < 15; k++) I.push({ id: 'i' + k, sku: 'T-' + k, name: 'صنف تجريبي ' + (k + 10), base_unit: 'قطعة', minimum_quantity: 0, current_sale_price: 5, at: { s2: k }, units_per_pack: 1, category: 'عام' });
    const locs = Object.keys(names).filter(id => mode !== 'one' || id === C).map(id => ({ id, name: names[id], kind: id === C ? 'central' : 'substore', branch_name: id === C ? null : F, can_view: true })).concat({ id: 'zz', name: 'مخزن مش مسموح', can_view: false });
    const cost = mode !== 'nocost', left = { n: 5 }, price = i => [60, 15, 40.25, 2.5, 90, 5][+i.id.slice(1)] || 3, day = n => new Date(Date.now() + n * 864e5).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }), profit = { s2: 1000, s3: 275 };
    const lots = [['i2', 's3', 12], ['i5', 's4', -3]], batch = loc => lots.filter(l => l[1] === loc).map(l => ({ id: 'L' + l[0], item_id: l[0], lot_number: 'T1', expiry_date: day(l[2]), remaining: 5 }));
    const snap = loc => { loc = loc || C; return { workspace_version: 2, location_id: loc, me: 'admin-1', can_manage: true, can_see_cost: cost, can_setup: true, can_request: true, can_receive: true, can_approve: true,
      items: I.map(i => { const { at, ...o } = i; return { ...o, on_hand: at[loc] || 0, available: at[loc] || 0, ...(cost ? { current_average_cost: price(i) } : {}) }; }), lots: batch(loc), suppliers: [], requests: [], movements: profit[loc] ? [{ id: 'm1', item_id: 'i0', movement_type: 'sale', created_at: new Date().toISOString(), quantity_delta: -1, ...(cost ? { profit_amount: profit[loc] } : {}) }] : [], imports: [], schedules: [], audit: [], counts: loc === 's2' ? [{ id: 'c1', title: 'جرد تجريبي', status: 'open', assigned_to: 'admin-1', assignee_name: 'موظف تجريبي', starts_at: new Date().toISOString(), due_at: new Date(Date.now() + 864e5).toISOString(), lines: [] }] : [], transfers: [], staff: [],
      alerts: loc === C ? Array.from({ length: left.n }, (_, k) => ({ id: 'al' + k, message: (k % 2 ? 'معدل السحب الحالي قد ينفد خلال أقل من أسبوع: ' : 'المخزون وصل للحد الأدنى: ') + I[k].name })) : [], branches: [{ id: 'b1', name: F }], locations: locs,
      balances: I.flatMap(i => Object.keys(i.at).map(l => ({ location_id: l, item_id: i.id, quantity: i.at[l] }))).concat({ location_id: 'zz', item_id: 'i0', quantity: 999 }) }; };
    // what the server function answers, from the same data
    const st = id => { const held = I.filter(i => id in i.at), money = cost && !(mode === 'part' && id === 's4'); return { id, name: names[id], kind: id === C ? 'central' : 'substore', branch_name: id === C ? null : F, in_stock: held.length, low: held.filter(i => i.minimum_quantity > 0 && i.at[id] <= i.minimum_quantity).length,
      expiring: batch(id).length, counts: id === 's2' ? 1 : 0, value: money ? held.reduce((t, i) => t + i.at[id] * price(i), 0) : null, profit: money ? profit[id] || 0 : null }; };
    const all = () => { const stores = Object.keys(names).map(st), sum = k => stores.some(s => s[k] != null) ? stores.reduce((t, s) => t + (s[k] || 0), 0) : null;
      return { today: day(0), can_see_cost: cost, items: I.length, pending: 0, stores, expiry: lots.map(l => ({ item_id: l[0], expiry_date: day(l[2]) })), total: { low: sum('low'), expiring: sum('expiring'), counts: sum('counts'), value: sum('value'), profit: sum('profit'), cost_stores: stores.filter(s => s.value != null).length } }; };
    const old = window.__fake.rpc;
    window.__fake.rpc = (n, a) => { window.__calls.push([n, a]); const ok = v => Promise.resolve({ data: JSON.parse(JSON.stringify(v)), error: null });
      if (n === 'inventory_stores_overview') return window.__mode === 'missing' ? Promise.resolve({ data: null, error: { code: 'PGRST202', message: 'Could not find the function' } }) : window.__mode === 'fail' ? Promise.resolve({ data: null, error: { message: 'Failed to fetch' } }) : ok(all());
      if (n === 'inventory_workspace_snapshot' || n === 'inventory_snapshot') return ok(snap(a && a.p_location));
      if (n === 'inventory_resolve_alert') { left.n--; return ok(null); }
      return old(n, a); };
    const go = () => document.querySelector('[data-goto="accounting"]').click(); go(); setTimeout(() => { window.SSMPDRenderAccounting.openInventory(); go(); }, 800);
  }, mode);
  return x;
}
(async () => {
  const browser = await chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, args: ['--no-sandbox'] });
  try {
    for (const width of [390, 1280]) {
      const { page, ctx, errors } = await open(browser, width, ''), T = s => page.locator(s).innerText(), flat = s => String(s).replace(/\s+/g, ' ').trim();
      const shot = async (name, full) => { if (!SHOTS) return; await page.addStyleTag({ content: '.toast,[class*="toast"]{display:none!important}' }); await page.waitForTimeout(350); await page.screenshot({ path: path.join(SHOTS, name + '-' + width + '.png'), fullPage: full !== false }); };
      const fits = async l => { const s = await page.evaluate(() => [document.documentElement.scrollWidth, innerWidth]); assert(s[0] <= s[1] + 1, width + ' ' + l + ' wider than the screen ' + s); };
      const count = n => page.evaluate(n => window.__calls.filter(c => c[0] === n).length, n), lastLoc = () => page.evaluate(() => window.__calls.filter(c => c[0] === 'inventory_workspace_snapshot').pop()[1].p_location);
      const home = async () => { await page.waitForSelector('[data-box="stores"]', { timeout: 20000 }); };
      await home();
      // the total and a row for each store, the empty one too; the figures of the server, nothing hidden
      assert.equal(await T('[data-total]'), '4,339.50'); assert.equal(flat(await T('[data-profit]')), '1,275 ج.م'); assert.equal(await page.locator('[data-part]').count(), 0);
      assert.deepEqual(await page.locator('[data-store]').evaluateAll(r => r.map(x => x.dataset.store)), ['s2', 's3', 's4', '00000000-0000-4000-8000-000000000001'], 'the fullest first, the empty one last');
      const cells = id => page.locator('[data-store="' + id + '"]').evaluate(r => ['.c1', '.c2', '.pr'].map(s => { const c = r.querySelector(s).cloneNode(true); c.querySelectorAll('i').forEach(i => i.remove()); return c.textContent.trim(); }));
      assert.deepEqual(await cells('s2'), ['13', '1', '2,650 ج.م']); assert.deepEqual(await cells('s3'), ['3', '2', '877 ج.م']); assert.match(await T('[data-store="00000000-0000-4000-8000-000000000001"]'), /مخزن تجريبي 1 \(الرئيسي\)[\s\S]*لا يوجد رصيد/);
      assert.deepEqual((await page.locator('.ova .calm-steps button').allInnerTexts()).map(flat), ['15 أصناف نشطة', '5 أصناف عند الحد الأدنى', '2 قرب انتهاء الصلاحية', '0 طلبات معلقة', '1 جرد مفتوح / متأخر']);
      assert(!/مش مسموح|999/.test(await T('.ova')), 'a store that is not the person\'s is not there'); assert(!/[٠-٩]/.test(await T('.ova'))); assert(!/افتحه|فاضي|ليها|مفيش|مش |اللي|بتاع|تاني/.test(await T('.ova')), 'plain professional words'); assert.equal(await count('inventory_stores_overview'), 1); assert.equal(await page.locator('script[src*="inventory-overview-all.js"]').count(), 1);
      await fits('all'); await shot('store-all');
      // rule 10: → on the right, ✕ on the left
      const [r, x] = await Promise.all(['رجوع', 'إغلاق'].map(l => page.locator('.ova .calm-top [aria-label="' + l + '"]').boundingBox())); assert(r.x > width / 2 && x.x < r.x, 'back on the right, close on the left');
      // items: totals over the stores, tags, search over all of them, «كل الأصناف»
      assert.equal(await page.locator('[data-item]').count(), 12); assert.match(await T('[data-item="i0"]'), /مخزن تجريبي 2: 30 · مخزن تجريبي 4: 10[\s\S]*40 سرنجة/); assert.match(await T('[data-item="i1"]'), /عند الحد الأدنى/); assert.match(await T('[data-item="i2"]'), /ينتهي خلال 12 يوم/); assert.match(await T('[data-item="i5"]'), /منتهي منذ 3 يوم/); assert.match(await T('[data-item="i5"]'), /8\.50/);
      await page.fill('[data-ova-q]', 'تجريبى 24'); assert.deepEqual(await page.locator('[data-item]').evaluateAll(n => n.map(x => x.dataset.item)), ['i14'], 'an item past the first 12 is found'); await page.fill('[data-ova-q]', 'مش موجود'); assert.match(await T('[data-rows]'), /لا يوجد صنف مطابق/); await page.fill('[data-ova-q]', ''); assert.equal(await page.locator('[data-item]').count(), 12);
      // alerts
      assert.equal(await page.locator('.ova-al>div').count(), 3); await page.click('[data-ova="alerts"]'); assert.equal(await page.locator('.ova-al>div').count(), 5); await page.click('[data-ova="done"] >> nth=0'); await page.waitForFunction(() => document.querySelectorAll('.ova-al>div').length === 4); assert.deepEqual(await page.evaluate(() => window.__calls.find(c => c[0] === 'inventory_resolve_alert')[1]), { p_id: 'al0' });
      // windows
      for (const [act, title] of [['how', 'شرح الشاشة'], ['more', 'المزيد'], ['place', 'المكان']]) {
        await page.click('.ova .calm-top [data-ova="' + act + '"]'); await page.waitForSelector('.ova-win dialog[open]'); assert.equal(await T('.ova-win h3'), title); await fits(title); await shot('window-' + act, false);
        const [a, b] = await Promise.all([0, 1].map(k => page.locator('.ova-win .calm-dlg-h [data-shut]').nth(k).boundingBox())); assert(a.x > b.x);
        if (act === 'how') await page.keyboard.press('Escape'); else await page.locator('.ova-win .calm-dlg-h [data-shut]').nth(act === 'more' ? 1 : 0).click(); assert.equal(await page.locator('.ova-win').count(), 0, title + ' closes');
      }
      const more = async a => { await page.click('.ova .calm-top [data-ova="more"]'); await page.click('.ova-win [data-ova="' + a + '"]'); };
      await more('print'); assert.equal(await page.evaluate(() => window.__printed), 1);
      await page.evaluate(() => { window.__keep = window.XLSX; window.XLSX = { utils: { book_new: () => ({ s: {} }), aoa_to_sheet: a => a, book_append_sheet: (b, s, n) => { b.s[n] = s; } }, writeFile: (b, f) => { window.__file = [f, b.s]; } }; }); await more('excel');
      const [name, sheets] = await page.evaluate(() => window.__file); assert.equal(name, 'Swnw-overview-all.xlsx'); assert.equal(sheets['المخازن'].length, 6); assert.deepEqual(sheets['المخازن'][5].slice(3), [5, 2, 1, 4339.5, 1275]); assert.equal(sheets['ملخص المخزون'].length, 16); await page.evaluate(() => { window.XLSX = window.__keep; });
      await more('search'); await page.waitForSelector('[data-ias] .ias-card'); await page.click('[data-ias-close]');
      await more('structure'); await page.waitForFunction(() => /المخازن والمسؤوليات/.test(document.body.innerText)); await page.evaluate(() => window.SSMPDRenderInventory.go('overview')); await home();
      // a figure of one list opens it; a figure of several stores asks which store
      await page.click('.calm-steps [data-v="items"]'); await page.waitForSelector('[data-item-q]'); await page.evaluate(() => window.SSMPDRenderInventory.go('overview')); await home();
      await page.click('.ova-ft [data-v="items"]'); await page.waitForSelector('[data-item-q]'); await page.evaluate(() => window.SSMPDRenderInventory.go('overview')); await home();
      await page.click('.calm-steps [data-v="pending"]'); await page.waitForFunction(() => /طلبات التوريد والصرف/.test(document.body.innerText)); await page.evaluate(() => window.SSMPDRenderInventory.go('overview')); await home();
      await page.click('.ova-lk'); await page.waitForFunction(() => /بيع مستلزمات لمريض/.test(document.body.innerText)); await page.evaluate(() => window.SSMPDRenderInventory.go('overview')); await home();
      await page.click('.ova-big'); assert.equal(await page.locator('[data-box="stores"]').count(), 1);
      await page.click('.calm-steps [data-v="low"]'); assert.deepEqual((await page.locator('.ova-mn button').allInnerTexts()).map(flat), ['مخزن تجريبي 3 2', 'مخزن تجريبي 4 2', 'مخزن تجريبي 2 1']); await shot('window-low', false); await page.click('.ova-win [data-v="s3"]');
      await page.waitForSelector('[data-item-stock]'); assert.equal(await lastLoc(), 's3'); assert.equal(await page.inputValue('[data-item-stock]'), 'low'); assert.equal(await page.inputValue('[data-w-location]'), 's3');
      await page.evaluate(() => window.SSMPDBackNav.back()); await home();
      await page.click('.calm-steps [data-v="expiring"]'); await page.click('.ova-win [data-v="s3"]'); await page.waitForSelector('[data-item-stock]'); assert.equal(await page.inputValue('[data-item-stock]'), 'expiring'); await page.evaluate(() => window.SSMPDBackNav.back()); await home();
      await page.click('.calm-steps [data-v="counts"]'); await page.click('.ova-win [data-v="s2"]'); await page.waitForFunction(() => /الجدول الدوري/.test(document.body.innerText)); await page.evaluate(() => window.SSMPDBackNav.back()); await home();
      // «عرض المخزن»: one store in the same look, with the figures and the buttons of its present screen, and back
      const store = async nm => { await page.waitForFunction(nm => { const b = document.querySelector('.ova .ova-hx [data-ova="place"]'); return b && b.innerText.trim() === 'المكان: ' + nm; }, nm); };
      const steps = async () => (await page.locator('.ova .calm-steps button').allInnerTexts()).map(flat);
      await page.click('[data-store="s2"] [data-ova="open"]'); await store('مخزن تجريبي 2'); assert.equal(await lastLoc(), 's2'); assert.equal(await page.locator('[data-box="stores"]').count(), 0); assert.equal(await page.locator('.inv-kpi').count(), 0);
      assert.match(await T('[data-box="total"]'), /قيمة المخزون بالتكلفة في مخزن تجريبي 2/); assert.equal(await T('[data-total]'), '2,650'); assert.equal(flat(await T('[data-profit]')), '1,000 ج.م');
      assert.deepEqual(await steps(), ['15 أصناف نشطة', '3 أصناف عند الحد الأدنى', '0 قرب انتهاء الصلاحية', '0 طلبات معلقة', '1 جرد مفتوح / متأخر'], 'the figures of the present screen of the store');
      assert.equal(await page.locator('[data-item]').count(), 12); assert.match(flat(await T('[data-item="i0"]')), /30 سرنجة/); assert.match(await T('[data-item="i1"]'), /عند الحد الأدنى/); assert(!/مخزن تجريبي 4|الرصيد الكلي/.test(await T('[data-box="items"]'))); await fits('one store'); await shot('one-store');
      assert(!/افتحه|فاضي|ليها|مفيش|مش |اللي|بتاع|تاني/.test(await T('.ova')));
      await page.fill('[data-ova-q]', 'تجريبي 24'); assert.equal(await page.locator('[data-item]').count(), 1); await page.fill('[data-ova-q]', '');
      const again = async () => { await page.evaluate(() => window.SSMPDRenderInventory.go('overview')); await store('مخزن تجريبي 2'); };
      for (const [v, stock] of [['low', 'low'], ['expiring', 'expiring'], ['items', 'all'], ['value', 'all']]) { await page.click('.ova .calm-hero [data-v="' + v + '"]'); await page.waitForSelector('[data-item-stock]'); assert.equal(await page.inputValue('[data-item-stock]'), stock, v); assert.equal(await page.inputValue('[data-w-location]'), 's2'); await again(); }
      for (const [v, re] of [['pending', 'طلبات التوريد والصرف'], ['counts', 'الجدول الدوري'], ['sales', 'بيع مستلزمات لمريض']]) { await page.click('.ova .calm-hero [data-v="' + v + '"]'); await page.waitForFunction(re => document.body.innerText.includes(re), re); await again(); }
      await page.click('.ova .calm-top [data-ova="how"]'); await shot('one-window-how', false); await page.keyboard.press('Escape');
      await page.click('.ova .calm-top [data-ova="more"]'); assert.deepEqual((await page.locator('.ova-mn button').allInnerTexts()).map(flat), ['تصدير Excel', 'طباعة / PDF', 'البحث في كل المخازن', 'إدارة الفروع والمخازن']); await page.keyboard.press('Escape');
      await more('print'); assert.equal(await page.evaluate(() => window.__printed), 2);
      await page.evaluate(() => { window.__keep = window.XLSX; window.XLSX = { utils: { table_to_book: (t, o) => ({ rows: t.rows.length, head: t.rows[0].innerText || t.rows[0].textContent, o }) }, writeFile: (b, f) => { window.__file = [f, b]; } }; }); await more('excel');
      const [f1, b1] = await page.evaluate(() => window.__file); assert.equal(f1, 'Swnw-overview.xlsx'); assert.equal(b1.rows, 13, 'the same table the present screen exports'); assert.match(b1.head, /الصنف[\s\S]*الرصيد[\s\S]*الحد الأدنى[\s\S]*سعر البيع/); await page.evaluate(() => { window.XLSX = window.__keep; }); await store('مخزن تجريبي 2');
      await more('structure'); await page.waitForFunction(() => /المخازن والمسؤوليات/.test(document.body.innerText)); await again();
      await page.click('[data-ova="place"]'); assert.equal(flat(await T('.ova-mn .on')), 'فرع تجريبي / مخزن تجريبي 2'); await shot('one-window-place', false); await page.click('.ova-win [data-ova="all"]'); await home(); assert.equal(await lastLoc(), null, '«كل المخازن» comes back to all the stores');
      await page.click('[data-ova="place"]'); await page.click('.ova-win [data-v="s4"]'); await store('مخزن تجريبي 4'); assert.equal(await lastLoc(), 's4'); assert.match(await T('[data-item="i5"]'), /منتهي منذ 3 يوم/);
      await page.evaluate(() => window.SSMPDBackNav.back()); await home();
      // the alerts belong to the central store, as today
      await page.click('[data-ova="place"]'); await page.click('.ova-win [data-v="00000000-0000-4000-8000-000000000001"]'); await store('مخزن تجريبي 1'); assert.equal(await page.locator('[data-box="alerts"]').count(), 1); await page.click('.ova .calm-top [aria-label="رجوع"]'); await home();
      // on the other screens «كل المخازن» stays the search over the stores
      await page.evaluate(() => window.SSMPDRenderInventory.go('items')); await page.waitForSelector('[data-item-q]'); await page.selectOption('[data-w-location]', '__all'); await page.waitForSelector('[data-ias]'); await page.click('[data-ias-close]');
      // a read that fails says so and tries again
      await page.evaluate(() => window.SSMPDRenderInventory.go('overview')); await home(); await page.evaluate(() => { window.__mode = 'fail'; }); await page.click('[data-store="s2"] [data-ova="open"]'); await store('مخزن تجريبي 2'); await page.click('[data-ova="place"]'); await page.click('.ova-win [data-ova="all"]'); await page.waitForSelector('.ova [role="alert"]');
      assert(!/fetch/i.test(await T('.ova'))); await page.evaluate(() => { window.__mode = ''; }); await page.click('[data-ova="retry"]'); await home();
      await page.click('.ova .calm-top [aria-label="رجوع"]'); await page.waitForFunction(() => !document.querySelector('.ova')); assert.deepEqual(errors, [], 'no page errors'); await ctx.close();
    }
    { // no cost right: no value, no profit, in no place
      const { page, ctx, errors } = await open(browser, 390, 'nocost'); await page.waitForSelector('[data-box="stores"]', { timeout: 20000 }); const t = await page.locator('.ova').innerText(); assert(!/التكلفة|ربح|2,650|4,339/.test(t)); assert.equal(await page.locator('[data-store]').count(), 4);
      if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'no-cost-390.png'), fullPage: true }); assert.deepEqual(errors, []); await ctx.close(); }
    { // the cost of some stores only: the total says so
      const { page, ctx } = await open(browser, 390, 'part'); await page.waitForSelector('[data-box="stores"]', { timeout: 20000 }); assert.equal(await page.locator('[data-total]').innerText(), '3,527'); assert.match(await page.locator('[data-part]').innerText(), /3 من 4/); assert.match(await page.locator('[data-store="s4"] .pr').innerText(), /—/); await ctx.close(); }
    for (const mode of ['one', 'missing']) { // one store, or a server without the function: the store itself opens
      const { page, ctx, errors } = await open(browser, 390, mode); await page.waitForSelector('.ova [data-box="items"]', { timeout: 20000 }); assert.equal(await page.locator('[data-box="stores"]').count(), 0, mode); assert.match(await page.locator('.ova .ova-hx').innerText(), /المكان: مخزن تجريبي 1/);
      assert.equal(await page.evaluate(() => window.__calls.filter(c => c[0] === 'inventory_stores_overview').length), mode === 'one' ? 0 : 1); await page.click('[data-ova="place"]'); assert.equal(await page.locator('.ova-win [data-ova="all"]').count(), mode === 'one' ? 0 : 1);
      if (mode === 'missing') { await page.click('.ova-win [data-ova="all"]'); await page.waitForSelector('[data-ias]'); } assert.deepEqual(errors, []); await ctx.close(); }
    { // the file of the screen does not load: the markup that was there before, with its figures and picker
      const { page, ctx, errors } = await open(browser, 390, 'nofile'); await page.waitForSelector('.inv-kpi', { timeout: 20000 }); assert.equal(await page.locator('.inv-kpi').count(), 7); assert.equal(await page.locator('[data-w-location]').count(), 1); assert.equal(await page.locator('[data-export]').count(), 1); assert.deepEqual(errors, []); await ctx.close(); }
    console.log('store-overview-all-dom passed');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
