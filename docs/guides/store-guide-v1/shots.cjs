// «دليل المخزن» — real phone screenshots for the guide (owner rule 2026-12-09: every guide has the phone screen with numbered
// call-outs, docs/guides/README.md). The REAL inventory screens (render-inventory.js + inventory-workspace.js, same scripts and CSS
// as index.html) at 390 × 844, scale 2, served by a local http server with a FAKE snapshot (inventory_workspace_snapshot) —
// same pattern as tests/inventory-locations-ui.cjs. Test data only: fake names («موظف تجربة 1», «مورد تجربة 1»), no patient,
// no live database. Writes <name>.png into .guide-out/store-src/shots/ (git-ignored).
// Run from the repo root: node docs/guides/store-guide-v1/shots.cjs   (PW_CHROMIUM=/path/to/chrome if playwright has no browser)
const path = require('path'), fs = require('fs'), http = require('http');
const ROOT = path.resolve(__dirname, '..', '..', '..');
let chromium; try { ({ chromium } = require('playwright')); } catch (e) { ({ chromium } = require('/opt/node-tools/node_modules/playwright')); }
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'store-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
const W = 390, H = 844, DPR = 2, failed = [];
const CENTRAL = '00000000-0000-4000-8000-000000000001';
const CSS = ['styles', 'inventory', 'finance-cash', 'finance-section-template', 'accounting-shell', 'back-nav'].map(n => 'assets/css/' + n + '.css').filter(f => fs.existsSync(path.join(ROOT, f)));
const JS = ['inventory-supplies', 'inventory-batch-dates', 'inventory-look', 'medicines-pricing', 'inventory-tracking', 'inventory-direct-invoice', 'inventory-workspace', 'inventory-catalog-import', 'inventory-fixed-price', 'render-inventory']
  .map(n => 'assets/js/inventory/' + n + '.js');

const items = [
  { id: 'i1', sku: 'INV-0001', name: 'جوانتي طبي مقاس M', base_unit: 'قطعة', units_per_pack: 100, category: 'مستلزمات', on_hand: 420, minimum_quantity: 200, current_average_cost: 1.5, highest_purchase_cost: 1.6, current_sale_price: 2, markup_percent: 25, use_standard_markup: true },
  { id: 'i2', sku: 'INV-0002', name: 'سرنجة 5 مل', base_unit: 'قطعة', units_per_pack: 50, category: 'مستلزمات', on_hand: 60, minimum_quantity: 100, current_average_cost: 2, highest_purchase_cost: 2, current_sale_price: 2.5, markup_percent: 25, use_standard_markup: true },
  { id: 'i3', sku: 'INV-0003', name: 'شاش معقم', base_unit: 'باكيت', units_per_pack: 10, category: 'مستلزمات', on_hand: 35, minimum_quantity: 20, current_average_cost: 6, highest_purchase_cost: 6, current_sale_price: 7.5, markup_percent: 25, use_standard_markup: true },
];
const line = (it, q, extra) => Object.assign({ item_id: it.id, item_name: it.name, quantity: q, allocations: [{ lot_id: 'l-' + it.id, lot_number: 'LOT-' + it.sku.slice(-2), quantity: q, expiry_date: '2027-10-31' }] }, extra || {});
const snap = {
  workspace_version: 2, location_id: CENTRAL, me: 'me', can_manage: true, can_setup: true, can_request: true, can_receive: true, can_approve: true,
  pricing_settings: { configured: true, markup_percent: 25, can_update: true },
  items, lots: items.map(i => ({ id: 'l-' + i.id, item_id: i.id, lot_number: 'LOT-' + i.sku.slice(-2), quantity: i.on_hand, expiry_date: '2027-10-31', location_id: CENTRAL })),
  suppliers: [{ id: 's1', name: 'مورد تجربة 1', phone: '01000000001', notes: 'توريد أسبوعي', active: true }, { id: 's2', name: 'مورد تجربة 2', phone: '01000000002', notes: '', active: true }],
  requests: [
    { id: 'r1', request_type: 'purchase', status: 'pending', requester_id: 'emp2', requester_name: 'موظف تجربة 2', supplier_id: 's1', supplier_name: 'مورد تجربة 1', requested_at: '2026-12-15T09:00:00Z', created_at: '2026-12-15T09:00:00Z', lines: [{ item_id: 'i2', item_name: 'سرنجة 5 مل', quantity: 500, requested_unit_cost: 2 }] },
    { id: 'r2', request_type: 'purchase', status: 'approved', requester_id: 'emp2', requester_name: 'موظف تجربة 2', supplier_id: 's2', supplier_name: 'مورد تجربة 2', requested_at: '2026-12-14T10:00:00Z', created_at: '2026-12-14T10:00:00Z', lines: [{ item_id: 'i1', item_name: 'جوانتي طبي مقاس M', quantity: 1000, requested_unit_cost: 1.6 }] },
  ],
  movements: [], alerts: [], imports: [], schedules: [], audit: [],
  branches: [{ id: 'b1', name: 'الفرع الرئيسي - حدائق الأهرام' }],
  locations: [
    { id: CENTRAL, name: 'المخزن الرئيسي المركزي', can_view: true },
    { id: 'nurse', name: 'التمريض', branch_name: 'الفرع الرئيسي - حدائق الأهرام', branch_id: 'b1', can_view: true },
    { id: 'fridge', name: 'الثلاجة', branch_name: 'الفرع الرئيسي - حدائق الأهرام', branch_id: 'b1', can_view: true },
  ],
  staff: [
    { location_id: CENTRAL, admin_id: 'me', responsibility: 'storekeeper', name: 'موظف تجربة 1' },
    { location_id: CENTRAL, admin_id: 'mgr', responsibility: 'manager', name: 'موظف تجربة 3' },
    { location_id: 'nurse', admin_id: 'me', responsibility: 'receiver', name: 'موظف تجربة 1' },
    { location_id: 'nurse', admin_id: 'sn', responsibility: 'senior_nursing', name: 'موظف تجربة 4' },
  ],
  counts: [
    { id: 'c1', title: 'جرد ديسمبر — التمريض', assigned_to: 'me', assignee_name: 'موظف تجربة 1', starts_at: '2026-12-15T08:00:00Z', due_at: '2026-12-20T20:00:00Z', status: 'open', lines: items.map(i => ({ id: 'cl-' + i.id, item_id: i.id, item_name: i.name, counted_quantity: null })) },
    { id: 'c2', title: 'جرد نوفمبر — الرئيسي', assigned_to: 'emp2', assignee_name: 'موظف تجربة 2', starts_at: '2026-11-28T08:00:00Z', due_at: '2026-11-30T20:00:00Z', status: 'submitted', lines: items.map(i => ({ id: 'cm-' + i.id, item_id: i.id, item_name: i.name, counted_quantity: i.on_hand })) },
  ],
  transfers: [
    { id: 't1000001', status: 'pending', created_at: '2026-12-16T08:00:00Z', source_id: CENTRAL, destination_id: 'nurse', receiver_id: 'me', can_storekeeper: true, can_manager: true, lines: [line(items[0], 100), line(items[2], 10)] },
    { id: 't2000002', status: 'approved', created_at: '2026-12-15T08:00:00Z', source_id: CENTRAL, destination_id: 'nurse', receiver_id: 'me', storekeeper_by: 'me', manager_by: 'mgr', can_storekeeper: true, can_manager: true, lines: [line(items[1], 50)] },
    { id: 't3000003', status: 'in_transit', created_at: '2026-12-14T08:00:00Z', source_id: CENTRAL, destination_id: 'nurse', receiver_id: 'me', storekeeper_by: 'me', manager_by: 'mgr', can_storekeeper: true, can_manager: true, lines: [line(items[0], 200)] },
  ],
};

const html = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
${CSS.map(c => `<link rel="stylesheet" href="/${c}">`).join('')}</head><body><div id="inventory-navigation" hidden></div><main class="view" id="r" style="padding:10px"></main>
<script>
window.SNAP=${JSON.stringify(snap)};window.calls=[];
window.SSMPDToast={error(){},success(){},show(){}};window.SSMPD_CONFIG={};
window.SSMPDAuth={currentAdmin:{id:'me',name:'موظف تجربة 1',role:'super_admin'}};
window.SSMPDRoles={canModuleAction:()=>true,canSeeTab:()=>true,has:()=>true,hasRole:()=>true,rolesOf:()=>['super_admin'],label:()=>'سوبر أدمن'};
window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},client:{rpc:function(n,a){calls.push([n,a]);
  if(n==='inventory_workspace_snapshot'){var d=JSON.parse(JSON.stringify(SNAP));d.location_id=(a&&a.p_location)||SNAP.location_id;return Promise.resolve({data:d});}
  if(n==='inventory_people')return Promise.resolve({data:[{id:'me',name:'موظف تجربة 1'},{id:'mgr',name:'موظف تجربة 3'},{id:'sn',name:'موظف تجربة 4'}]});
  return Promise.resolve({data:null});},
  from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;}}};
</script>
${['assets/js/latin-digits.js', 'assets/js/money-format.js'].filter(f => fs.existsSync(path.join(ROOT, f))).concat(JS).map(s => `<script src="/${s}"></script>`).join('\n')}
<script>SSMPDRenderInventory.render(document.getElementById('r'))</script></body></html>`;

async function shot(page, name, marks, fn) {
  try {
    if (fn) await fn();
    await page.waitForTimeout(350); await mark(page, marks || []);
    const miss = await page.evaluate(ms => ms.filter(m => !Array.from(document.querySelectorAll(m.sel)).some(e => e.getClientRects().length)).map(m => m.sel), marks || []);
    if (miss.length) throw new Error('no element for ' + miss.join(' | '));
    await page.screenshot({ path: path.join(OUT, name + '.png') }); await clear(page); console.log('ok', name);
  } catch (e) { failed.push(name + ': ' + e.message.split('\n')[0]); console.log('FAIL', name, e.message.split('\n')[0]); await clear(page).catch(() => {}); }
}
const center = (page, sel) => page.locator(sel).first().evaluate(e => e.scrollIntoView({ block: 'center' }));
const inModal = (page, sel) => page.locator(sel).first().evaluate(e => { const m = e.closest('.inv-modal,.ic-modal'); if (m) m.scrollTop = 0; e.scrollIntoView({ block: 'center', inline: 'center' }); });
const wide = (page, sel) => page.locator(sel).first().evaluate(e => e.scrollIntoView({ block: 'center', inline: 'center' }));
async function tall(page, h, fn) { await page.setViewportSize({ width: W, height: h }); try { await fn(); } finally { await page.setViewportSize({ width: W, height: H }); } }
const top = (page, sel) => page.locator(sel).first().evaluate(e => { e.scrollIntoView({ block: 'start' }); scrollBy(0, -90); });
async function closeModals(page) { await page.evaluate(() => document.querySelectorAll('.modal-backdrop').forEach(m => m.remove())); }
async function go(page, view) {
  const groups = { overview: 'overview', items: 'stock', balances: 'stock', requests: 'operations', transfers: 'operations', usage: 'operations', sales: 'operations', supplies: 'operations', counts: 'stocktakes', imports: 'stocktakes', reports: 'reporting', movements: 'reporting' };
  await closeModals(page);
  if (view === 'suppliers') { await go(page, 'requests'); await page.click('[data-view="suppliers"]'); await page.waitForTimeout(300); return; }
  await page.click('[data-group="' + groups[view] + '"]');
  if (view !== 'overview') await page.click('[data-view="' + view + '"]');
  await page.waitForTimeout(300); await page.evaluate(() => scrollTo(0, 0));
}

(async () => {
  const server = http.createServer((req, res) => {
    const url = decodeURIComponent(req.url.split('?')[0]);
    if (url === '/') { res.setHeader('content-type', 'text/html; charset=utf-8'); return res.end(html); }
    const file = path.join(ROOT, url);
    if (!file.startsWith(ROOT) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { res.statusCode = 404; return res.end(); }
    res.setHeader('content-type', file.endsWith('.css') ? 'text/css' : file.endsWith('.woff2') ? 'font/woff2' : 'text/javascript'); res.end(fs.readFileSync(file));
  }).listen(0);
  const exe = process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const browser = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.accept().catch(() => {}));
  try {
    await page.goto('http://localhost:' + server.address().port + '/'); await page.waitForSelector('[data-w-location]', { timeout: 15000 });

    // 1. getting in: the store picker + the five sections
    await shot(page, 'open', [{ sel: '[data-w-location]', n: 1 }, { sel: '.fc-group-nav', n: 2, pad: 2 }]);
    // 2. stores setup (GM / super admin)
    await shot(page, 'structure-open', [{ sel: '[data-w-open-structure]', n: 1 }], () => center(page, '[data-w-open-structure]'));
    await page.click('[data-w-open-structure]'); await page.waitForTimeout(400);
    await shot(page, 'structure', [{ sel: '[data-w-new-location]', n: 1 }, { sel: '[data-w-assign]', n: 2 }], () => center(page, '[data-w-new-location]'));
    await page.click('[data-w-assign]'); await page.waitForTimeout(300);
    await shot(page, 'structure-assign', [{ sel: '.inv-modal', n: 1, pad: 2 }]);
    await closeModals(page);

    // 3. new item
    await go(page, 'items');
    await shot(page, 'item-add', [{ sel: '[data-add-item]', n: 1 }, { sel: '[data-import-catalog]', n: 2 }], () => center(page, '[data-add-item]'));
    await page.click('[data-add-item]'); await page.waitForSelector('.inv-modal [name="name"]');
    await page.fill('.inv-modal [name="name"]', 'كمامة طبية 3 طبقات'); await page.fill('.inv-modal [name="category"]', 'مستلزمات');
    await page.fill('.inv-modal [name="unit"]', 'قطعة'); await page.fill('.inv-modal [name="units"]', '50');
    await shot(page, 'item-form-1', [{ sel: '.inv-modal [name="name"]', n: 1 }, { sel: '.inv-modal [name="category"]', n: 2 }, { sel: '.inv-modal [name="unit"]', n: 3 }, { sel: '.inv-modal [name="units"]', n: 4 }],
      () => inModal(page, '.inv-modal [name="name"]'));
    await page.fill('.inv-modal [name="minimum"]', '100');
    await shot(page, 'item-form-2', [{ sel: '.inv-modal [name="minimum"]', n: 5 }, { sel: '.inv-modal [name="markup"]', n: 6 }, { sel: '.inv-modal [name="price"]', n: 7 }, { sel: '.inv-modal [data-save]', n: 8 }],
      () => center(page, '.inv-modal [name="markup"]'));
    await closeModals(page);
    await page.click('[data-import-catalog]'); await page.waitForSelector('.ic-modal');
    await shot(page, 'item-excel', [{ sel: '.ic-modal', n: 1, pad: 2 }]);
    await closeModals(page);

    // 4. selling prices
    await shot(page, 'price-edit', [{ sel: '[data-edit-item="i1"]', n: 1 }, { sel: '[data-item-pricing]', n: 2 }, { sel: '[data-standard-markup]', n: 3 }], () => center(page, '[data-edit-item="i1"]'));
    await page.click('[data-edit-item="i1"]'); await page.waitForTimeout(400);
    await shot(page, 'price-method', [{ sel: '.inv-modal [name="use_standard"]', n: 1 }, { sel: '.inv-modal [name="markup"]', n: 2 }, { sel: '.inv-modal [name="price"]', n: 3 }],
      () => center(page, '.inv-modal [name="price"]'));
    await closeModals(page);

    // 5. transfers
    await go(page, 'transfers');
    await shot(page, 'transfer-list', [{ sel: '[data-w-new-transfer]', n: 1 }], () => top(page, '[data-w-new-transfer]'));
    await page.click('[data-w-new-transfer]'); await page.waitForSelector('.inv-modal [name="src"]');
    await page.selectOption('.inv-modal [name="src"]', CENTRAL); await page.selectOption('.inv-modal [name="dst"]', 'nurse');
    await page.waitForTimeout(200); await page.selectOption('.inv-modal [name="receiver"]', 'me').catch(() => {});
    await page.fill('[data-w-tline] input', '100').catch(() => {});
    await shot(page, 'transfer-form', [{ sel: '.inv-modal [name="src"]', n: 1 }, { sel: '.inv-modal [name="dst"]', n: 2 }, { sel: '.inv-modal [name="receiver"]', n: 3 }, { sel: '[data-w-tline]', n: 4 }, { sel: '.inv-modal [data-save]', n: 5 }],
      () => top(page, '.inv-modal [name="src"]'));
    await closeModals(page);
    await shot(page, 'transfer-approve', [{ sel: '[data-w-review="t1000001|storekeeper|1"]', n: 1 }, { sel: '[data-w-review="t1000001|manager|1"]', n: 2 }], () => center(page, '[data-w-review="t1000001|storekeeper|1"]'));
    await shot(page, 'transfer-dispatch', [{ sel: '[data-w-dispatch="t2000002"]', n: 1 }], () => center(page, '[data-w-dispatch="t2000002"]'));
    await page.click('[data-w-receive="t3000003"]'); await page.waitForTimeout(400);
    await shot(page, 'transfer-receive', [{ sel: '.inv-modal [data-w-allocation]', n: 1 }, { sel: '.inv-modal [name="note"]', n: 2 }, { sel: '.inv-modal [data-save]', n: 3 }]);
    await closeModals(page);

    // 6. issuing for use inside the center
    await page.selectOption('[data-w-location]', 'nurse'); await page.waitForTimeout(500);
    await go(page, 'usage');
    await tall(page, 1100, () => shot(page, 'usage', [{ sel: '[data-w-usage] [name="item"]', n: 1 }, { sel: '[data-w-usage] [name="quantity"]', n: 2 }, { sel: '[data-w-usage] [name="note"]', n: 3 }, { sel: '[data-w-usage] button[type="submit"]', n: 4 }],
      async () => { await page.fill('[data-w-usage] [name="quantity"]', '5'); await page.fill('[data-w-usage] [name="note"]', 'غرفة الكشف 2'); await page.locator('[data-w-usage] button[type="submit"]').first().evaluate(e => { e.scrollIntoView({ block: 'end' }); scrollBy(0, 40); }); }));
    await page.selectOption('[data-w-location]', CENTRAL); await page.waitForTimeout(500);

    // 7. suppliers + purchase request + receiving invoice + direct invoice
    await go(page, 'suppliers');
    await shot(page, 'supplier-add', [{ sel: '[data-add-supplier]', n: 1 }], () => top(page, '[data-add-supplier]'));
    await page.click('[data-add-supplier]'); await page.waitForTimeout(300);
    await shot(page, 'supplier-form', [{ sel: '.inv-modal [name="name"]', n: 1 }, { sel: '.inv-modal [name="phone"]', n: 2 }, { sel: '.inv-modal [data-save]', n: 3 }]);
    await go(page, 'requests');
    await shot(page, 'request-list', [{ sel: '[data-new-request]', n: 1 }, { sel: '[data-inv-direct-invoice]', n: 2 }, { sel: '[data-view="suppliers"]', n: 3 }], () => top(page, '[data-new-request]'));
    await page.click('[data-new-request]'); await page.waitForSelector('.inv-modal [name="type"]');
    await page.selectOption('.inv-modal [name="type"]', 'purchase'); await page.waitForTimeout(200); await page.selectOption('.inv-modal [name="supplier"]', { label: 'مورد تجربة 1' }).catch(() => {});
    await tall(page, 2400, () => shot(page, 'request-form', [{ sel: '.inv-modal [name="type"]', n: 1 }, { sel: '.inv-modal [name="supplier"]', n: 2 }, { sel: '.inv-modal [data-add-line]', n: 3 }, { sel: '.inv-modal [data-save]', n: 4 }], () => page.evaluate(() => { const m = document.querySelector('.inv-modal'); m.style.maxHeight = 'none'; m.style.overflow = 'visible'; m.closest('.modal-backdrop').scrollTop = 0; })));
    await go(page, 'requests');
    await shot(page, 'request-approve', [{ sel: '[data-review="r1"][data-approve="1"]', n: 1 }, { sel: '[data-fulfill="r2"][data-kind="purchase"]', n: 2 }], () => wide(page, '[data-review="r1"][data-approve="1"]'));
    await page.click('[data-fulfill="r2"][data-kind="purchase"]'); await page.waitForTimeout(400);
    await tall(page, 1500, () => shot(page, 'receive-invoice', [{ sel: '.inv-modal [name="reference"]', n: 1 }, { sel: '.inv-modal [name="invoice_date"]', n: 2 }, { sel: '.inv-modal [name="cost"]', n: 3 }, { sel: '.inv-modal [data-save]', n: 4 }],
      () => inModal(page, '.inv-modal [name="reference"]')));
    await closeModals(page);

    // 8. stock count
    await go(page, 'counts');
    await shot(page, 'count-list', [{ sel: '[data-w-new-count]', n: 1 }, { sel: '[data-w-monthly]', n: 2 }, { sel: '[data-w-count-edit]', n: 3 }, { sel: '[data-w-count-approve]', n: 4 }], async () => { await top(page, '[data-w-new-count]'); await page.locator('[data-w-count-edit]').first().evaluate(e => e.scrollIntoView({ block: 'nearest', inline: 'center' })); });
    await page.click('[data-w-count-edit]'); await page.waitForSelector('[data-w-cline]').catch(() => {});
    await shot(page, 'count-enter', [{ sel: '[data-w-cline] [name="qty"]', n: 1 }, { sel: '.inv-modal [name="submit"]', n: 2 }, { sel: '.inv-modal [data-save]', n: 3 }],
      async () => { await page.fill('[data-w-cline] [name="qty"]', '418').catch(() => {}); });
    await closeModals(page);

    // 9. write-off
    await go(page, 'items');
    await page.locator('[data-writeoff=""]').first().click(); await page.waitForTimeout(300);
    await page.fill('.inv-modal [name="qty"]', '2').catch(() => {}); await page.fill('.inv-modal [name="note"]', 'عبوة اتفتحت واتلوثت').catch(() => {});
    await shot(page, 'writeoff', [{ sel: '.inv-modal [name="item"]', n: 1 }, { sel: '.inv-modal [name="kind"]', n: 2 }, { sel: '.inv-modal [name="qty"]', n: 3 }, { sel: '.inv-modal [name="note"]', n: 4 }]);
    await closeModals(page);
    if (errors.length) console.log('page errors', errors.slice(0, 8));
  } finally { await browser.close(); server.close(); }
  if (failed.length) { console.log('FAILED', failed); process.exitCode = 1; }
})().catch(e => { console.error(e); process.exit(1); });
