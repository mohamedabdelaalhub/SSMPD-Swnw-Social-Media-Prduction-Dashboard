// ci:fast
// «كل المخازن» (owner 2026-12-20 «موافق المخزن ب»): the store picker's first option opens a view-only search across every store the
// user may view, one card per item = total + one chip per store with its quantity (orange at / below the minimum); a chip opens that
// store with the item searched. Real inventory-workspace.js + render-inventory.js + lazy-load.js (the panel file is lazy-loaded),
// snapshot mocked like the live `inventory_workspace_snapshot` (balances already filtered by the server to viewable stores).
// Every control is clicked: the option, the search box (Arabic variants), ✕, Esc, the outside click and a store chip — at 390 and 1440.
// On the inventory screens (the overview opens all the stores instead, tests/store-overview-all-dom.cjs).
// A user with one viewable store gets no «كل المخازن» option. SHOTS=1 [SHOTS_DIR=…] saves screenshots.
const fs = require('fs'), path = require('path'), http = require('http'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const page_html = (who) => `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/inventory.css"><link rel="stylesheet" href="/assets/css/finance-cash.css"></head><body><div id="inventory-navigation" hidden></div><main class="view" id="r"></main>
<script>
window.calls=[];window.SSMPDToast={error:function(t){(window.toasts=window.toasts||[]).push(t)},success:function(){}};
var WHO=${JSON.stringify(who)};
var items=[{id:'g1',sku:'SUP-0142',name:'جوانتي لاتكس مقاس M',base_unit:'قطعة',minimum_quantity:10,category:'مستلزمات',on_hand:120,available:120},
 {id:'g2',sku:'DEN-0031',name:'جوانتي معقم مقاس 7.5',base_unit:'زوج',minimum_quantity:0,category:'أسنان',on_hand:0,available:0},
 {id:'s1',sku:'SUP-0200',name:'سرنجة 5 مل',base_unit:'قطعة',minimum_quantity:0,category:'مستلزمات',on_hand:300,available:300},
 {id:'z1',sku:'SUP-0999',name:'جوانتي نيتريل',base_unit:'قطعة',minimum_quantity:0,category:'مستلزمات',on_hand:0,available:0}];
var locs=WHO==='single'?[{id:'nurse',name:'فرعي مستلزمات تمريض',branch_name:'الفرع الرئيسي - حدائق الأهرام',can_view:true}]
 :[{id:'main',name:'رئيسي مستلزمات',branch_name:'الفرع الرئيسي - حدائق الأهرام',can_view:true},{id:'dent',name:'رئيسي أسنان',branch_name:'الفرع الرئيسي - حدائق الأهرام',can_view:true},
   {id:'nurse',name:'فرعي مستلزمات تمريض',branch_name:'الفرع الرئيسي - حدائق الأهرام',can_view:true},{id:'hidden',name:'مخزن غير مسموح',can_view:false}];
var balances=[{location_id:'main',item_id:'g1',quantity:120},{location_id:'nurse',item_id:'g1',quantity:8},{location_id:'dent',item_id:'g2',quantity:40},{location_id:'main',item_id:'s1',quantity:300},{location_id:'hidden',item_id:'g1',quantity:999}];
function snap(loc){return {workspace_version:2,location_id:loc,me:'admin',can_manage:WHO!=='single',can_setup:false,can_request:true,can_receive:true,can_approve:false,items:items,lots:[],suppliers:[],requests:[],movements:[],alerts:[],imports:[],schedules:[],audit:[],branches:[{id:'b1',name:'الفرع الرئيسي - حدائق الأهرام'}],locations:locs,staff:[],balances:balances,transit:[],transfers:[],counts:[]};}
window.SSMPDAuth={currentAdmin:{id:'admin'}};window.SSMPDRoles={canModuleAction:function(){return true},canSeeTab:function(){return true}};
window.SSMPDDb={taskPeople:function(){return Promise.resolve([])},client:{rpc:function(n,a){calls.push([n,a]);if(n==='inventory_people')return Promise.resolve({data:[{id:'admin',name:'محمد'}]});if(n==='inventory_workspace_snapshot')return Promise.resolve({data:JSON.parse(JSON.stringify(snap(a.p_location||(WHO==='single'?'nurse':'main'))))});return Promise.resolve({data:null});}}};
</script><script src="/assets/js/lazy-load.js"></script><script src="/assets/js/inventory/inventory-workspace.js"></script><script src="/assets/js/inventory/inventory-batch-dates.js"></script><script src="/assets/js/inventory/inventory-tracking.js"></script><script src="/assets/js/inventory/render-inventory.js"></script><script>SSMPDRenderInventory.render(document.getElementById('r'))</script></body></html>`;
(async () => {
  const served = [];
  const server = http.createServer((req, res) => { const url = decodeURIComponent(req.url.split('?')[0]); if (url === '/' || url === '/single') { res.setHeader('content-type', 'text/html'); return res.end(page_html(url === '/' ? 'keeper' : 'single')); }
    served.push(url); const file = path.join(root, url); if (!file.startsWith(root) || !fs.existsSync(file)) { res.statusCode = 404; return res.end(); } res.setHeader('content-type', file.endsWith('.css') ? 'text/css' : 'text/javascript'); res.end(fs.readFileSync(file)); }).listen(0);
  const port = server.address().port, browser = await chromium.launch({ args: ['--no-sandbox'] });
  const shots = process.env.SHOTS ? path.resolve(process.env.SHOTS_DIR || 'tmp/inventory-all-stores') : null; if (shots) fs.mkdirSync(shots, { recursive: true });
  try {
    for (const width of [390, 1440]) {
      const page = await browser.newPage({ viewport: { width, height: width < 500 ? 844 : 900 }, deviceScaleFactor: shots ? 2 : 1 }), errors = [];
      page.on('pageerror', e => errors.push(e.message));
      await page.goto('http://localhost:' + port + '/'); await page.waitForSelector('.ova [data-box="items"]'); await page.evaluate(() => SSMPDRenderInventory.go('items')); await page.waitForSelector('[data-w-location]');
      // the picker: «كل المخازن (3)» first, the store not allowed is not counted
      const first = await page.$eval('[data-w-location] option', o => [o.value, o.textContent]);
      assert.deepEqual(first, ['__all', 'كل المخازن (3)'], width + ': «كل المخازن» is the first option');
      if (width === 390) assert.equal(served.includes('/assets/js/inventory/inventory-all-stores.js'), false, 'the panel file is lazy (not loaded before use)');
      const before = await page.evaluate(() => calls.filter(c => c[0] === 'inventory_workspace_snapshot').length);
      await page.selectOption('[data-w-location]', '__all'); await page.waitForSelector('[data-ias] .ias-card');
      assert.equal(await page.$eval('[data-w-location]', s => s.value), 'main', 'the picker stays on the working store (view-only mode)');
      assert.equal(await page.evaluate(() => calls.filter(c => c[0] === 'inventory_workspace_snapshot').length), before, 'no extra server call: the loaded snapshot already has every viewable store');
      assert.equal(await page.locator('[data-ias] .ias-card').count(), 3, 'empty search = items that have stock somewhere');
      // search with Arabic variants (ى / ي)
      await page.fill('[data-ias-q]', 'جوانتى');
      assert.equal(await page.locator('.ias-card').count(), 3, 'three gloves match');
      const g1 = page.locator('[data-ias-card="g1"]');
      assert.match(await g1.locator('.ias-tot').textContent(), /^128\s*قطعة$/, 'total over the viewable stores only (not the hidden 999)');
      assert.match(await g1.locator('.ias-sub').textContent(), /موجود في 2 مخازن/);
      assert.deepEqual(await g1.locator('.ias-chip').evaluateAll(n => n.map(x => [x.textContent.trim(), x.classList.contains('low')])), [['رئيسي مستلزمات 120', false], ['فرعي مستلزمات تمريض 8', true]], 'one chip per store with its quantity, orange at / below the minimum');
      assert.match(await page.locator('[data-ias-card="g2"] .ias-sub').textContent(), /موجود في مخزن واحد/);
      assert.match(await page.locator('[data-ias-card="z1"]').textContent(), /غير متوفر في أي مخزن/, 'an item with no stock still answers the search');
      assert.equal(await page.locator('[data-ias-card="g1"] .ias-chip:has-text("غير مسموح")').count(), 0, 'a store the user may not view never shows');
      await page.fill('[data-ias-q]', 'SUP-0200'); assert.equal(await page.locator('.ias-card').count(), 1, 'search by code');
      await page.fill('[data-ias-q]', 'لا يوجد شيء'); assert.equal(await page.locator('.ias-card').count(), 0); assert.equal(await page.textContent('[data-ias-count]'), 'لا توجد أصناف مطابقة');
      const fits = await page.evaluate(() => ({ w: innerWidth, d: document.documentElement.scrollWidth, p: document.querySelector('.ias-panel').scrollWidth <= document.querySelector('.ias-panel').clientWidth + 1 }));
      assert.ok(fits.d <= fits.w + 1 && fits.p, width + ': nothing overflows ' + JSON.stringify(fits));
      if (shots) { await page.fill('[data-ias-q]', 'جوانتي'); await page.screenshot({ path: path.join(shots, 'all-stores-' + width + '.png') }); }
      // ✕ closes
      await page.click('[data-ias-close]'); assert.equal(await page.locator('[data-ias]').count(), 0, '✕ closes');
      // Esc closes
      await page.selectOption('[data-w-location]', '__all'); await page.waitForSelector('[data-ias]'); await page.keyboard.press('Escape'); assert.equal(await page.locator('[data-ias]').count(), 0, 'Esc closes');
      // outside click closes (desktop has a margin around the panel)
      if (width > 768) { await page.selectOption('[data-w-location]', '__all'); await page.waitForSelector('[data-ias]'); await page.mouse.click(8, 8); assert.equal(await page.locator('[data-ias]').count(), 0, 'outside click closes'); }
      // a chip opens that store with the item searched
      await page.selectOption('[data-w-location]', '__all'); await page.waitForSelector('[data-ias]'); await page.fill('[data-ias-q]', 'جوانتي لاتكس');
      await page.click('[data-ias-card="g1"] [data-ias-go="nurse"]');
      await page.waitForFunction(() => calls.some(c => c[0] === 'inventory_workspace_snapshot' && c[1].p_location === 'nurse'));
      await page.waitForSelector('[data-item-q]');
      assert.equal(await page.locator('[data-ias]').count(), 0, 'the panel closes');
      assert.equal(await page.$eval('[data-w-location]', s => s.value), 'nurse', 'the picker now shows the chosen store');
      assert.equal(await page.$eval('[data-item-q]', i => i.value), 'جوانتي لاتكس مقاس M', 'the store opens on its items with the item searched');
      if (shots) await page.screenshot({ path: path.join(shots, 'after-chip-' + width + '.png') });
      assert.deepEqual(errors, [], 'no page errors'); await page.close();
    }
    // one viewable store → no «كل المخازن»
    const page = await browser.newPage({ viewport: { width: 390, height: 844 } }); await page.goto('http://localhost:' + port + '/single'); await page.waitForSelector('.ova [data-box="items"]'); await page.evaluate(() => SSMPDRenderInventory.go('items')); await page.waitForSelector('[data-w-location]');
    assert.equal(await page.locator('[data-w-location] option[value="__all"]').count(), 0, 'one store: no «كل المخازن»'); await page.close();
    console.log('PASS inventory «كل المخازن»: first option, lazy panel, Arabic search by name / code, totals over viewable stores, per-store chips (orange at minimum), ✕ / Esc / outside close, chip opens that store with the item searched — at 390 and 1440; hidden for one-store users.');
  } finally { await browser.close(); server.close(); }
})().catch(e => { console.error(e); process.exit(1); });
