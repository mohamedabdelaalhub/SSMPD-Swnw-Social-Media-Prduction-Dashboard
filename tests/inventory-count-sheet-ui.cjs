// ci:fast
// «ورقة جرد» (request #49): one store / every viewable store, system balance only for stores the person manages, no price in any output,
// back arrow + ✕, retry. Real inventory-workspace.js + render-inventory.js + lazy-load.js + swnw-print.js; the server snapshot is mocked
// per store like `inventory_workspace_snapshot` (balances = all viewable stores, lots / can_manage = the asked store).
// SHOTS=1 [SHOTS_DIR=…] saves screenshots, a sample PDF and the Excel rows.
const fs = require('fs'), path = require('path'), http = require('http'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const page_html = (who) => `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/inventory.css"></head><body><div id="inventory-navigation" hidden></div><main class="view" id="r"></main>
<script>
window.calls=[];window.toasts=[];window.SSMPDToast={error:function(t){toasts.push(t)},success:function(){}};
var WHO=${JSON.stringify(who)};
var items=[{id:'g1',sku:'TS-001',name:'قفاز تجربة M',base_unit:'علبة',category:'مستلزمات',minimum_quantity:0,current_average_cost:777.77,sale_price:888.88},
 {id:'s1',sku:'TS-003',name:'محلول تجربة 500 مل',base_unit:'زجاجة',category:'مستلزمات',minimum_quantity:0,current_average_cost:777.77},
 {id:'z1',sku:'TS-020',name:'لاصق تجربة',base_unit:'قطعة',category:'مستلزمات',minimum_quantity:0}];
var locs=[{id:'main',name:'مخزن تجربة الرئيسي',can_view:true},{id:'nurse',name:'مخزن تجربة التمريض',can_view:true},{id:'hidden',name:'مخزن غير مسموح',can_view:false}];
if(WHO==='single')locs=[locs[1]];
if(WHO==='manager')locs=locs.slice(0,2);
var balances=[{location_id:'main',item_id:'g1',quantity:12},{location_id:'main',item_id:'s1',quantity:35},{location_id:'nurse',item_id:'g1',quantity:4},{location_id:'hidden',item_id:'z1',quantity:9}];
if(WHO==='single')balances=balances.filter(function(b){return b.location_id==='nurse'});
var lots={main:[{item_id:'s1',expiry_date:'2027-09-30',remaining:24,unit_cost:777.77},{item_id:'s1',expiry_date:'2027-01-31',remaining:8,unit_cost:777.77}],nurse:[]};
window.broken=false;
function snap(loc){var manage=WHO==='manager'||(WHO==='mixed'&&loc==='main');return {workspace_version:2,location_id:loc,me:'admin',can_manage:manage,can_see_cost:true,can_setup:WHO==='manager',can_request:false,can_receive:false,can_approve:false,items:items,lots:lots[loc]||[],suppliers:[],requests:[],movements:[],alerts:[],imports:[],schedules:[],audit:[],branches:[],locations:locs,staff:[],balances:balances,transit:[],transfers:[],counts:[]};}
window.SSMPDAuth={currentAdmin:{id:'admin'}};window.SSMPDRoles={canModuleAction:function(){return true},canSeeTab:function(){return true}};
window.SSMPDDb={taskPeople:function(){return Promise.resolve([])},client:{rpc:function(n,a){calls.push([n,a]);if(n==='inventory_people')return Promise.resolve({data:[{id:'admin',name:'تجربة'}]});if(n==='inventory_workspace_snapshot'){if(broken)return Promise.resolve({error:{message:'x'}});return Promise.resolve({data:JSON.parse(JSON.stringify(snap(a.p_location||locs[0].id)))});}return Promise.resolve({data:null});}}};
</script><script src="/assets/js/lazy-load.js"></script><script src="/assets/js/swnw-print.js"></script><script src="/assets/js/inventory/inventory-workspace.js"></script><script src="/assets/js/inventory/inventory-batch-dates.js"></script><script src="/assets/js/inventory/inventory-tracking.js"></script><script src="/assets/js/inventory/render-inventory.js"></script><script>
SSMPDPrint.open=function(html){window.printed=html};
window.sheets=[];window.XLSX={utils:{book_new:function(){return {names:[],data:[]}},aoa_to_sheet:function(r){return {rows:r}},book_append_sheet:function(wb,ws,n){wb.names.push(n);wb.data.push(ws.rows)}},writeFile:function(wb,f){sheets.push({file:f,names:wb.names,data:wb.data})}};
window.SSMPDXlsx={ready:function(){return Promise.resolve(window.XLSX)}};
SSMPDRenderInventory.render(document.getElementById('r'))</script></body></html>`;
(async () => {
  const server = http.createServer((req, res) => { const url = decodeURIComponent(req.url.split('?')[0]); if (/^\/(manager|viewer|mixed|single)$/.test(url)) { res.setHeader('content-type', 'text/html'); return res.end(page_html(url.slice(1))); }
    const file = path.join(root, url); if (!file.startsWith(root) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { res.statusCode = 404; return res.end(); } res.setHeader('content-type', file.endsWith('.css') ? 'text/css' : 'text/javascript'); res.end(fs.readFileSync(file)); }).listen(0);
  const base = 'http://localhost:' + server.address().port, browser = await chromium.launch({ args: ['--no-sandbox'] });
  const shots = process.env.SHOTS ? path.resolve(process.env.SHOTS_DIR || 'tmp/inventory-count-sheet') : null; if (shots) fs.mkdirSync(shots, { recursive: true });
  const openItems = async (page, who) => {
    await page.goto(base + '/' + who); await page.waitForSelector('.ova [data-box="items"]');   // the overview has its own «المكان» (2026-12-28)
    await page.click('[data-group="stock"]');
    if (!await page.$('[data-w-count-sheet]')) await page.click('[data-view="items"]');
    await page.waitForSelector('[data-w-count-sheet]', { timeout: 5000 });
  };
  const openSheet = async (page) => { await page.click('[data-w-count-sheet]'); await page.waitForSelector('[data-ics-print]:not([disabled])'); };
  try {
    for (const width of [390, 1440]) {
      const page = await browser.newPage({ viewport: { width, height: width < 500 ? 844 : 900 }, deviceScaleFactor: shots ? 2 : 1 }), errors = [];
      page.on('pageerror', e => errors.push(e.message));
      await openItems(page, 'manager'); await openSheet(page);
      assert.equal(await page.$$eval('[data-ics-store]', b => b.length), 3, 'all + 2 viewable stores');
      assert.equal(await page.$$eval('[data-ics-close]', b => b.length), 2, 'back arrow and ✕');
      // the back arrow sits on the right of the ✕
      const x = await page.$$eval('[data-ics-close]', b => b.map(e => e.getBoundingClientRect().x)); assert.ok(x[0] > x[1], 'arrow is on the right');
      assert.equal(await page.$$eval('[data-ics-balance]', b => b.length), 1);
      if (shots) await page.screenshot({ path: path.join(shots, 'window-' + width + '.png') });

      // every store, with balances
      await page.click('[data-ics-print]'); let html = await page.evaluate(() => window.printed);
      assert.match(html, /ورقة جرد — كل المخازن/); assert.match(html, /المخازن في هذه الورقة: مخزن تجربة الرئيسي، مخزن تجربة التمريض/); assert.match(html, /رصيد السيستم/); assert.match(html, /31\/01\/2027/); assert.match(html, /30\/09\/2027/);
      assert.match(html, /أصناف ليس لها رصيد في أي مخزن/); assert.match(html, /TS-020/); assert.doesNotMatch(html, /غير مسموح/); assert.doesNotMatch(html, /777\.77|888\.88|سعر|تكلفة/);
      assert.ok(html.includes('اسم القائم بالجرد') && html.includes('التوقيع'));
      const main = await page.evaluate(() => window.SSMPDInventoryCountSheet.storeRows(snap('main'), 'main').map(r => [r.code, r.expiry, r.quantity]));
      assert.deepEqual(main, [['TS-001', '', 12], ['TS-003', '2027-01-31', 8], ['TS-003', '2027-09-30', 24], ['TS-003', '', 3]], 'one line per expiry + the rest without a date');
      if (shots && width === 390) { const pdf = await browser.newPage(); await pdf.route('https://mohamedabdelaalhub.github.io/**', r => { const f = path.join(root, decodeURIComponent(new URL(r.request().url()).pathname).replace(/^\/[^/]+\//, '')); return fs.existsSync(f) ? r.fulfill({ path: f, headers: { 'access-control-allow-origin': '*' } }) : r.abort(); }); await pdf.setContent(html, { waitUntil: 'networkidle' }); await pdf.pdf({ path: path.join(shots, 'sample.pdf'), format: 'A4', printBackground: true, preferCSSPageSize: true }); await pdf.close(); }
      await page.click('[data-ics-excel]'); await page.waitForFunction(() => window.sheets.length === 1);
      let xl = await page.evaluate(() => window.sheets[0]);
      assert.deepEqual(xl.names, ['مخزن تجربة الرئيسي', 'مخزن تجربة التمريض', 'بدون رصيد']); assert.doesNotMatch(JSON.stringify(xl), /777\.77|888\.88|سعر|تكلفة/); assert.match(JSON.stringify(xl), /رصيد السيستم/);

      assert.doesNotMatch(html, /المسموح لك بها/);
      // balances off
      await page.uncheck('[data-ics-balance]'); await page.click('[data-ics-print]'); html = await page.evaluate(() => window.printed);
      assert.doesNotMatch(html, /رصيد السيستم/); await page.check('[data-ics-balance]');
      // one store
      await page.click('[data-ics-store="nurse"]'); await page.click('[data-ics-print]'); html = await page.evaluate(() => window.printed);
      assert.match(html, /ورقة جرد — مخزن تجربة التمريض/); assert.doesNotMatch(html, /TS-003|أصناف ليس لها رصيد/);
      await page.click('[data-ics-excel]'); await page.waitForFunction(() => window.sheets.length === 2);
      assert.deepEqual(await page.evaluate(() => window.sheets[1].names), ['مخزن تجربة التمريض']);
      // closing: back arrow, ✕, Esc, outside
      for (const how of ['arrow', 'x', 'esc', 'outside']) {
        if (!await page.$('.ics-back')) await openSheet(page);
        if (how === 'arrow') await page.click('[aria-label="رجوع"][data-ics-close]');
        else if (how === 'x') await page.click('[aria-label="إغلاق"][data-ics-close]');
        else if (how === 'esc') await page.keyboard.press('Escape'); else await page.mouse.click(4, 4);
        assert.equal(await page.$('.ics-back'), null, how + ' closes');
      }
      // the same window from «الجرد» ← «جلسات ومواعيد الجرد»
      await page.click('[data-group="stocktakes"]'); if (!await page.$('.inv-card [data-w-count-sheet]')) await page.click('[data-view="counts"]');
      await page.click('.inv-card [data-w-count-sheet]'); await page.waitForSelector('[data-ics-print]:not([disabled])'); await page.click('[aria-label="إغلاق"][data-ics-close]');
      await openItems(page, 'manager');
      // a failed read shows a retry, and the outputs stay off until it works
      await page.evaluate(() => { window.broken = true; }); await page.click('[data-w-count-sheet]'); await page.waitForSelector('[data-ics-retry]');
      assert.equal(await page.$eval('[data-ics-print]', b => b.disabled), true);
      await page.evaluate(() => { window.broken = false; }); await page.click('[data-ics-retry]'); await page.waitForSelector('[data-ics-print]:not([disabled])');
      assert.deepEqual(errors, []);

      // may view but not manage: no tick, no system balance anywhere
      await openItems(page, 'viewer'); await openSheet(page);
      assert.equal(await page.$('[data-ics-balance]'), null);
      await page.click('[data-ics-print]'); html = await page.evaluate(() => window.printed); assert.doesNotMatch(html, /رصيد السيستم/);
      await page.click('[data-ics-excel]'); await page.waitForFunction(() => window.sheets.length === 1); assert.doesNotMatch(JSON.stringify(await page.evaluate(() => window.sheets[0])), /رصيد السيستم/);
      // not the whole branch: the sheet and the file say so, and never claim «every store»
      assert.match(await page.textContent('.ics-panel'), /كل المخازن المسموح لك بها/);
      assert.match(html, /تشمل المخازن المسموح لك بها فقط/); assert.match(html, /أصناف ليس لها رصيد في المخازن المذكورة/); assert.doesNotMatch(html, /في أي مخزن/);
      assert.match(JSON.stringify(await page.evaluate(() => window.sheets[0])), /تشمل المخازن المسموح لك بها فقط/);
      // manages one store only: the column appears for that store only
      await openItems(page, 'mixed'); await openSheet(page); await page.click('[data-ics-print]'); html = await page.evaluate(() => window.printed);
      assert.equal((html.match(/رصيد السيستم/g) || []).length, 1);
      await page.click('[data-ics-store="nurse"]'); assert.equal(await page.$('[data-ics-balance]'), null);
      // one viewable store: no «كل المخازن»
      await openItems(page, 'single'); await openSheet(page); assert.equal(await page.$$eval('[data-ics-store]', b => b.length), 1);
      await page.close();
    }
    console.log('inventory count sheet ui: OK');
  } finally { await browser.close(); server.close(); }
})().catch(e => { console.error(e); process.exit(1); });
